import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCBackground
import OCCore
import OCExport
import OCRecording

/// Immutable export revision: the export captures the project value
/// and its source lease up front. Edits made while rendering creates
/// a newer revision in the UI; the running export keeps rendering
/// the captured one. Other documents and new captures stay usable
/// throughout.
public struct StudioExportRevision: Sendable {
    public var document: StudioProjectDocument
    public var packageURL: URL
    public var journal: EventJournal
    public var backgroundAssets: [String: CGImage]

    public init(
        document: StudioProjectDocument,
        packageURL: URL,
        journal: EventJournal,
        backgroundAssets: [String: CGImage] = [:]
    ) {
        self.document = document
        self.packageURL = packageURL
        self.journal = journal
        self.backgroundAssets = backgroundAssets
    }

    /// Captures the current on-disk project plus its journal and
    /// background assets as one revision. Smoothing applies once here,
    /// not per frame.
    public static func capture(packageURL: URL) throws -> StudioExportRevision {
        let loaded = try StudioStore.open(packageURL: packageURL)
        return try capture(document: loaded.document, packageURL: packageURL)
    }

    /// Captures in-memory decisions (unsaved edits included) against
    /// the package's sources. Pass `backgroundAssets` when exporting
    /// an unsaved custom background image held only in memory.
    public static func capture(
        document: StudioProjectDocument,
        packageURL: URL,
        backgroundAssets: [String: CGImage]? = nil
    ) throws -> StudioExportRevision {
        let loaded = try StudioStore.open(packageURL: packageURL)
        var journal = try loaded.loadJournal()
        if document.cursor.smoothing > 0 {
            journal = EventJournal(
                document: EventJournalDocument(
                    events: CursorSmoothing.smooth(events: journal.events, strength: document.cursor.smoothing)))
        }
        let resolvedAssets: [String: CGImage]
        if let backgroundAssets {
            resolvedAssets = backgroundAssets
        } else {
            resolvedAssets = try StudioStore.loadBackgroundAssets(
                document: document, packageURL: packageURL)
        }
        return StudioExportRevision(
            document: document, packageURL: packageURL, journal: journal,
            backgroundAssets: resolvedAssets)
    }

    func sourceURL(name: String) -> URL {
        packageURL
            .appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
            .appendingPathComponent(name, isDirectory: false)
    }
}

public enum StudioRenderer {
    /// Exports one revision to `outputURL` through the common render
    /// graph: video frames render per preset tick, audio mixes per
    /// the timeline gain map, then both mux without re-encoding.
    /// Progress runs 0–1; cancel removes partials and throws
    /// `studioExportCancelled`.
    public static func export(
        revision: StudioExportRevision,
        preset: StudioExportPreset,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let document = revision.document
        let segments = StudioTimeMap.normalized(document.segments)
        let duration = StudioTimeMap.duration(segments: segments)
        guard duration > 0, document.source.width > 0, document.source.height > 0 else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "empty-timeline"])
        }
        let rawCanvas = Self.expectedCanvasSize(document: document, preset: preset)
        let canvas = VideoCapability.normalize(width: rawCanvas.0, height: rawCanvas.1)
        let verdict = await VideoCapability.validate(
            width: canvas.width, height: canvas.height, frameRate: preset.frameRate, codec: preset.codec)
        guard verdict.supported else {
            throw OCError(
                code: .recordingUnsupportedConfig,
                details: ["reason": verdict.reason ?? "encoder-rejected"])
        }
        let staging = outputURL.deletingLastPathComponent()
            .appendingPathComponent("studio-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let cancelled: @Sendable () throws -> Void = {
            if isCancelled?() == true {
                throw OCError(code: .studioExportCancelled)
            }
        }
        do {
            try cancelled()
            let pass = ExportPass(
                revision: revision, preset: preset, staging: staging, progress: progress,
                isCancelled: isCancelled, cancelled: cancelled)
            let assembled = try await assembleExport(pass)
            try cancelled()
            try swapIntoPlace(assembled, at: outputURL)
            progress?(1)
        }
    }

    /// Computes the output canvas dimensions including any background
    /// padding before encoder capability validation.
    private static func expectedCanvasSize(
        document: StudioProjectDocument, preset: StudioExportPreset
    ) -> (Int, Int) {
        if case .none = preset.fit, let style = document.background.style {
            let layout = BackgroundLayoutSolver.layout(
                contentSize: CGSize(width: document.source.width, height: document.source.height),
                style: style)
            return (
                max(Int(layout.canvasSize.width.rounded(.up)), 1),
                max(Int(layout.canvasSize.height.rounded(.up)), 1)
            )
        }
        return StudioExportSizing.canvasSize(
            preset: preset, sourceWidth: document.source.width, sourceHeight: document.source.height)
    }

    /// Atomically swaps the assembled file into place: a failed,
    /// cancelled, or crashed export must leave any previous export at
    /// the destination untouched.
    private static func swapIntoPlace(_ assembled: URL, at outputURL: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: outputURL.path) {
            _ = try manager.replaceItemAt(outputURL, withItemAt: assembled)
        } else {
            try manager.moveItem(at: assembled, to: outputURL)
        }
    }

    /// One export pass: video render, audio mix, and final assembly
    /// inside staging. Inputs travel as one bundle to stay within the
    /// parameter-count rule.
    private struct ExportPass: Sendable {
        let revision: StudioExportRevision
        let preset: StudioExportPreset
        let staging: URL
        let progress: (@Sendable (Double) -> Void)?
        let isCancelled: (@Sendable () -> Bool)?
        let cancelled: @Sendable () throws -> Void
    }

    private static func assembleExport(_ pass: ExportPass) async throws -> URL {
        try pass.cancelled()
        let videoURL = pass.staging.appendingPathComponent("video.mp4")
        try await renderVideo(
            revision: pass.revision, preset: pass.preset, outputURL: videoURL,
            progress: { value in pass.progress?(value * 0.7) }, isCancelled: pass.isCancelled)
        try pass.cancelled()
        let audioURL = try await mixAudio(
            revision: pass.revision, preset: pass.preset, staging: pass.staging,
            progress: { value in pass.progress?(0.7 + value * 0.2) }, isCancelled: pass.isCancelled)
        try pass.cancelled()
        let finalURL = pass.staging.appendingPathComponent("final.mp4")
        if let audioURL {
            try await mux(
                videoURL: videoURL, audioURL: audioURL, outputURL: finalURL,
                progress: { value in pass.progress?(0.9 + value * 0.1) },
                isCancelled: pass.isCancelled)
        } else {
            try FileManager.default.moveItem(at: videoURL, to: finalURL)
        }
        return finalURL
    }

    // MARK: - Audio pass

    static func mixAudio(
        revision: StudioExportRevision,
        preset: StudioExportPreset,
        staging: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws -> URL? {
        guard preset.includeAudio else {
            return nil
        }
        let plan = AudioMixPlan.build(revision: revision)
        guard plan.hasTracks else {
            return nil
        }
        let outputURL = staging.appendingPathComponent("audio.m4a")
        try await AudioMixer.mix(plan: plan, outputURL: outputURL, progress: progress, isCancelled: isCancelled)
        return outputURL
    }

    // MARK: - Mux

    static func mux(
        videoURL: URL, audioURL: URL, outputURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        guard
            let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
            let compositionVideo = composition.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw OCError(code: .studioExportFailed, recovery: .retry, details: ["stage": "mux-video"])
        }
        let videoRange = try await CMTimeRange(
            start: .zero, duration: videoAsset.load(.duration))
        try compositionVideo.insertTimeRange(videoRange, of: videoTrack, at: .zero)
        if let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
            let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        {
            let audioRange = try await CMTimeRange(
                start: .zero, duration: min(audioAsset.load(.duration), videoAsset.load(.duration)))
            try compositionAudio.insertTimeRange(audioRange, of: audioTrack, at: .zero)
        }
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        guard
            let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else {
            throw OCError(code: .studioExportFailed, recovery: .retry, details: ["stage": "mux-session"])
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.exportAsynchronously {}
        while true {
            if isCancelled?() == true {
                session.cancelExport()
                throw OCError(code: .studioExportCancelled)
            }
            switch session.status {
            case .completed:
                progress?(1)
                return
            case .failed, .cancelled:
                throw OCError(code: .studioExportFailed, recovery: .retry, details: ["stage": "mux-export"])
            default:
                progress?(Double(session.progress))
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
}
