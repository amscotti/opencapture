import AVFoundation
import AppKit
import CoreGraphics
import Foundation
import OCBackground
import OCCore
import OCDesign
import OCRecording
import OCStudio
import SwiftUI

/// Inspector rail sections (§3.4 Studio surface).
public enum StudioInspectorSection: String, Sendable, Hashable, Equatable, CaseIterable, Identifiable {
    case cursor
    case clicks
    case keys
    case camera
    case background
    case zoom
    case callouts
    case audio

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .cursor: return StudioStrings.sectionCursor
        case .clicks: return StudioStrings.sectionClicks
        case .keys: return StudioStrings.sectionKeys
        case .camera: return StudioStrings.sectionCamera
        case .background: return StudioStrings.sectionBackground
        case .zoom: return StudioStrings.sectionZoom
        case .callouts: return StudioStrings.sectionCallouts
        case .audio: return StudioStrings.sectionAudio
        }
    }

    public var symbol: String {
        switch self {
        case .cursor: return "cursorarrow"
        case .clicks: return "circle.circle"
        case .keys: return "keyboard"
        case .camera: return "video"
        case .background: return "photo"
        case .zoom: return "magnifyingglass"
        case .callouts: return "text.bubble"
        case .audio: return "speaker.wave.2"
        }
    }
}

/// One open Studio document: decisions plus the edit stack, journal,
/// transport, and proxy preview. View state (playhead, rail section,
/// timeline zoom) lives outside the undo stack.
@Observable @MainActor
public final class StudioDocumentModel {
    public var document: StudioProjectDocument
    public private(set) var stack = StudioCommandStack()
    public var journal: EventJournal
    public var capabilities: StudioCapabilities
    /// Package on disk (nil until first save for new documents).
    public var packageURL: URL?
    public var playhead: Double = 0
    public var isPlaying = false
    public var previewImage: CGImage?
    public var previewIsStale = false
    public var section: StudioInspectorSection = .cursor
    /// Timeline pixels per second (view state).
    public var pointsPerSecond = 40.0
    /// Selected timeline range for cut (nil = no selection).
    public var selection: Range<Double>?
    public var selectedCalloutID: UUID?
    public var showGuides = false
    public var presentedError: PresentedError?
    public var exportModel: StudioExportModel?
    /// True while the export sheet shows (model-owned so menu
    /// actions and the toolbar share one presentation path).
    /// True while the unsaved-changes close confirmation shows.
    public var closeConfirmPresented = false

    public weak var undoManager: UndoManager? {
        didSet { undoManager?.levelsOfUndo = stack.depthLimit }
    }
    /// Persists decisions (injected by the host; tests use a spy).
    public var onSave: ((StudioProjectDocument) throws -> Void)?
    /// Renders exported files (injected by the host for preview/export).
    public var previewService = StudioPreviewService()
    /// Runs the export for a sheet model (host-injected; receives the
    /// preset, destination, progress, and cancel poll).
    public var exportPreparation: (() throws -> StudioExportRunner)?
    public var onPresentExport: ((StudioExportModel) -> Void)?

    var playbackTimer: Timer?
    var playGeneration = 0
    var previewTask: Task<Void, Never>?
    /// Cancelled on pause/close so a slow clip render cannot start
    /// audio after the transport shows paused.
    var audioPreviewTask: Task<Void, Never>?
    var audioPlayer: AVPlayer?
    var activeAudioClipURL: URL?
    var cachedSmoothedStrength: Double = -1
    var cachedSmoothedCount: Int = -1
    var cachedSmoothedJournal: EventJournal?
    var savedDocument: StudioProjectDocument

    /// Renders a 30s mixed-audio clip from `time` (host-injected).
    public var audioClipProvider: ((StudioProjectDocument, URL, Double) async throws -> URL)?
    /// Opens a host file picker for a custom background image (host-injected).
    public var customBackgroundPicker: (() -> URL?)?
    /// Loaded/pending custom background images held in memory for preview
    /// and export; unsaved files are only written into `assets/` on save.
    public var backgroundImages: [String: CGImage] = [:]
    /// Pending PNG bytes keyed by `assets/<filename>`, flushed on save.
    public var pendingBackgroundAssets: [String: Data] = [:]

    public init(
        document: StudioProjectDocument,
        journal: EventJournal,
        capabilities: StudioCapabilities,
        packageURL: URL? = nil
    ) {
        self.document = document
        self.savedDocument = document
        self.journal = journal
        self.capabilities = capabilities
        self.packageURL = packageURL
    }

    /// Loads, validates, and PNG-normalizes a custom background image
    /// into in-memory pending state (disk `assets/` stays untouched until save).
    public func setCustomBackgroundImage(from url: URL) {
        do {
            let decoded = try StudioStore.loadBackgroundAsset(from: url)
            let name = "\(StudioPackageLayout.assetsDirectory)/background-\(UUID().uuidString.lowercased()).png"
            backgroundImages[name] = decoded.image
            pendingBackgroundAssets[name] = decoded.pngData
            var style = document.background.style ?? StudioBackgroundInspector.defaultStyle()
            style.fill = .customImage(assetName: name)
            set(\.background.style, to: style, label: StudioStrings.backgroundChooseImage)
            refreshPreviewBackgroundAssets()
        } catch let error as OCError {
            presentedError = ErrorPresentation.present(error)
        } catch {
            presentedError = ErrorPresentation.present(
                OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"]))
        }
    }

    public func refreshPreviewBackgroundAssets() {
        let images = backgroundImages
        Task {
            await previewService.setBackgroundAssets(images)
            requestPreview()
        }
    }

    // MARK: - Derived state

    public var segments: [StudioSegment] {
        StudioTimeMap.normalized(document.segments)
    }

    public var timelineDuration: Double {
        StudioTimeMap.duration(segments: segments)
    }

    public var isDirty: Bool {
        document != savedDocument
    }

    public var canUndo: Bool {
        stack.canUndo
    }

    public var canRedo: Bool {
        stack.canRedo
    }

    public var frameInterval: Double {
        1 / max(document.source.frameRate, 1)
    }

    // MARK: - Editing

    /// Performs one undoable command, refreshes preview, and registers
    /// the inverse with the window's UndoManager so the standard Edit
    /// menu stays in lockstep with the stack.
    public func perform(_ command: any StudioCommand) {
        if stack.perform(command, on: &document) {
            registerForUndo()
        }
        undoManager?.setActionName(command.label)
        requestPreview()
    }

    public func undo() {
        if let manager = undoManager, !manager.isUndoing {
            if manager.canUndo {
                manager.undo()
            }
            return
        }
        stack.undo(on: &document)
        registerForRedo()
        undoManager?.setActionName(stack.redoLabel ?? "Redo")
        requestPreview()
    }

    public func redo() {
        if let manager = undoManager, !manager.isRedoing {
            if manager.canRedo {
                manager.redo()
            }
            return
        }
        stack.redo(on: &document)
        registerForUndo()
        undoManager?.setActionName(stack.undoLabel ?? "Undo")
        requestPreview()
    }

    private func registerForUndo() {
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.undo() }
        }
    }

    private func registerForRedo() {
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.redo() }
        }
    }

    /// Convenience: set one decision value through the undo stack.
    /// Sliders pass a coalesce key so a drag is one undo step.
    public func set<Value: Sendable & Equatable>(
        _ keyPath: WritableKeyPath<StudioProjectDocument, Value>,
        to new: Value,
        label: String,
        coalesceKey: String? = nil
    ) {
        guard document[keyPath: keyPath] != new else {
            return
        }
        perform(
            StudioValueCommand(
                label: label, keyPath: keyPath, old: document[keyPath: keyPath], new: new,
                coalesceKey: coalesceKey))
    }

    /// Undo-stack-backed binding for one decision value.
    public func decisionBinding<Value: Sendable & Equatable>(
        _ keyPath: WritableKeyPath<StudioProjectDocument, Value>,
        label: String,
        coalesceKey: String? = nil
    ) -> Binding<Value> {
        Binding(
            get: { self.document[keyPath: keyPath] },
            set: { self.set(keyPath, to: $0, label: label, coalesceKey: coalesceKey) })
    }

    // MARK: - Trim/cut/split

    public func splitAtPlayhead() {
        guard
            let source = StudioTimeMap.sourceTime(at: playhead, segments: segments)
        else {
            return
        }
        let snapped = StudioTimeMap.quantize(source, frameRate: document.source.frameRate)
        guard let next = StudioTimeMap.split(document.segments, at: snapped) else {
            return
        }
        var updated = document
        updated.segments = next
        perform(StudioReplaceCommand(label: StudioStrings.timelineSplit, old: document, new: updated))
    }

    public func cutSelection() {
        guard let selection, selection.lowerBound < selection.upperBound else {
            return
        }
        let frameRate = document.source.frameRate
        let start = StudioTimeMap.sourceTime(at: selection.lowerBound, segments: segments)
            .map { StudioTimeMap.quantize($0, frameRate: frameRate) }
        // A selection dragged to the very end maps past the last
        // segment (`sourceTime` is strictly inside); clamp it to the
        // last source end so a tail cut is performable.
        let endSource =
            StudioTimeMap.sourceTime(at: selection.upperBound, segments: segments)
            ?? segments.map(\.sourceEnd).max()
        let end = endSource.map { StudioTimeMap.quantize($0, frameRate: frameRate) }
        guard let start, let end, end > start else {
            return
        }
        var updated = document
        updated.segments = StudioTimeMap.cut(document.segments, range: start..<end)
        self.selection = nil
        perform(StudioReplaceCommand(label: StudioStrings.timelineCut, old: document, new: updated))
    }

    /// Sets the timeline selection from the range-drag gesture,
    /// clamped to the kept timeline and forced non-empty.
    public func selectTimelineRange(_ range: Range<Double>) {
        let duration = timelineDuration
        guard duration > 0 else {
            selection = nil
            return
        }
        let lower = min(max(range.lowerBound, 0), duration)
        let upper = min(max(range.upperBound, 0), duration)
        guard upper - lower > 1 / 1000 else {
            return
        }
        selection = lower..<upper
    }

    public func trimSegment(id: UUID, edge: StudioTimeMap.TrimEdge, to time: Double, coalesceKey: String) {
        let snapped = StudioTimeMap.quantize(time, frameRate: document.source.frameRate)
        let maxDuration = document.source.duration > 0 ? document.source.duration : Double.greatestFiniteMagnitude
        guard
            let next = StudioTimeMap.trim(
                document.segments, id: id, edge: edge, to: snapped,
                minDuration: frameInterval, maxDuration: maxDuration),
            next != document.segments
        else {
            return
        }
        var updated = document
        updated.segments = next
        perform(
            StudioReplaceCommand(
                label: StudioStrings.timelineTrim, old: document, new: updated, coalesceKey: coalesceKey))
        clampPlayhead()
    }

    /// Updates one segment's playback rate and remaps zoom keys so each
    /// key stays anchored to the same source video moment.
    public func setSegmentRate(id: UUID, rate: Double) {
        guard rate.isFinite else {
            return
        }
        let clamped = StudioSegment.clampRate(rate)
        guard let next = StudioTimeMap.setRate(document.segments, id: id, rate: clamped),
            next != document.segments
        else {
            return
        }
        var updated = document
        updated.segments = next
        if !document.zoom.keys.isEmpty {
            updated.zoom.keys = StudioTimeMap.remapZoomKeys(
                document.zoom.keys, from: document.segments, to: next)
        }
        perform(StudioReplaceCommand(label: StudioStrings.timelineSpeed, old: document, new: updated))
        clampPlayhead()
    }

    /// Nudges one trim boundary by whole frames: the
    /// keyboard/VoiceOver trim path (drag uses `trimSegment`
    /// directly). Frame-index arithmetic keeps repeated steps
    /// exact; the sub-nanosecond bias keeps the pre-snapped
    /// target on the intended frame through `quantize`'s
    /// round-down instead of sticking on float error.
    public func nudgeTrim(id: UUID, edge: StudioTimeMap.TrimEdge, byFrames frames: Int) {
        guard frames != 0, let segment = segments.first(where: { $0.id == id }) else {
            return
        }
        let frameRate = document.source.frameRate
        guard frameRate > 0 else {
            return
        }
        let current = edge == .start ? segment.sourceStart : segment.sourceEnd
        let index = Int((current * frameRate).rounded())
        let target = Double(index + frames) / frameRate + 0.000_000_001
        trimSegment(
            id: id, edge: edge, to: target,
            coalesceKey: "trim-\(id.uuidString)-\(edge == .start ? "start" : "end")")
    }

    // MARK: - Smart zoom

    public func generateSmartZoom() {
        let events = SmartZoomGenerator.mapEvents(journal.events, segments: segments)
        let keys = SmartZoomGenerator.generate(
            events: events, duration: timelineDuration,
            sourceWidth: Double(document.source.width), sourceHeight: Double(document.source.height))
        var updated = document
        updated.zoom = StudioZoomTrack(keys: keys)
        perform(StudioReplaceCommand(label: StudioStrings.zoomGenerate, old: document, new: updated))
    }

    public func clearZoom() {
        var updated = document
        updated.zoom = StudioZoomTrack()
        perform(StudioReplaceCommand(label: StudioStrings.zoomClear, old: document, new: updated))
    }

    public func addZoomKey(scale: Double) {
        var updated = document
        var keys = updated.zoom.keys
        keys.removeAll { abs($0.time - playhead) < frameInterval / 2 }
        keys.append(
            StudioZoomKey(time: playhead, centerX: 0.5, centerY: 0.5, scale: scale, origin: .manual))
        keys.sort { $0.time < $1.time }
        updated.zoom = StudioZoomTrack(keys: keys)
        perform(StudioReplaceCommand(label: StudioStrings.zoomAddKey, old: document, new: updated))
    }

    // MARK: - Callouts

    public func addCallout(_ callout: StudioCallout) {
        var updated = document
        updated.callouts.append(callout)
        updated.callouts.sort { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        selectedCalloutID = callout.id
        perform(StudioReplaceCommand(label: StudioStrings.calloutsAddUndo, old: document, new: updated))
    }

    @discardableResult
    public func addCallout(kind: StudioCalloutKind) -> StudioCallout {
        let start = min(max(playhead, 0), timelineDuration)
        let end = min(max(start + 3.0, start + 0.25), max(timelineDuration, start + 0.25))
        let callout = StudioCallout(
            kind: kind,
            startTime: start,
            endTime: end,
            text: kind == .text ? StudioStrings.calloutsDefaultNote : "")
        addCallout(callout)
        return callout
    }

    public func updateCallout(_ callout: StudioCallout, coalesceKey: String? = nil) {
        guard let index = document.callouts.firstIndex(where: { $0.id == callout.id }) else {
            return
        }
        guard document.callouts[index] != callout else {
            return
        }
        var updated = document.callouts
        updated[index] = callout
        updated.sort { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        set(\.callouts, to: updated, label: StudioStrings.calloutsEditUndo, coalesceKey: coalesceKey)
    }

    public func removeCallout(id: UUID) {
        guard document.callouts.contains(where: { $0.id == id }) else {
            return
        }
        var updated = document
        updated.callouts.removeAll { $0.id == id }
        if selectedCalloutID == id {
            selectedCalloutID = updated.callouts.first?.id
        }
        perform(StudioReplaceCommand(label: StudioStrings.calloutsRemoveUndo, old: document, new: updated))
    }

    public func clearCallouts() {
        guard !document.callouts.isEmpty else {
            return
        }
        var updated = document
        updated.callouts = []
        selectedCalloutID = nil
        perform(StudioReplaceCommand(label: StudioStrings.calloutsClear, old: document, new: updated))
    }

}
