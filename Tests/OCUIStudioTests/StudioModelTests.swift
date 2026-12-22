import AppKit
import Foundation
import OCCore
import OCRecording
import OCStudio
import Testing

@testable import OCUIStudio

private func testDocument() -> StudioProjectDocument {
    StudioProjectDocument(
        source: StudioSource(
            kind: .bundle,
            files: StudioSourceFiles(
                screen: "screen.mp4", mic: ["mic.m4a"], system: "system.m4a",
                camera: "camera.mp4", journal: "events.json"),
            width: 1280, height: 720, duration: 10, frameRate: 30),
        segments: [StudioSegment(sourceStart: 0, sourceEnd: 10)])
}

@MainActor
private func testModel() -> StudioDocumentModel {
    StudioDocumentModel(
        document: testDocument(),
        journal: EventJournal(document: EventJournalDocument(events: [])),
        capabilities: StudioCapabilities(
            hasJournal: true, hasCamera: true, hasMic: true, hasSystemAudio: true, hasMixedAudio: false))
}

@Suite struct StudioStackTests {
    @Test @MainActor func valueCommandAppliesAndReverts() {
        var stack = StudioCommandStack()
        var document = testDocument()
        stack.perform(
            StudioValueCommand(
                label: "Cursor size", keyPath: \.cursor.scale, old: 1, new: 2),
            on: &document)
        #expect(document.cursor.scale == 2)
        #expect(stack.canUndo)
        stack.undo(on: &document)
        #expect(document.cursor.scale == 1)
        #expect(stack.canRedo)
        stack.redo(on: &document)
        #expect(document.cursor.scale == 2)
    }

    @Test @MainActor func gestureCoalescesToOneUndoStep() {
        var stack = StudioCommandStack()
        var document = testDocument()
        for scale in [1.5, 2.0, 2.5] {
            stack.perform(
                StudioValueCommand(
                    label: "Cursor size", keyPath: \.cursor.scale,
                    old: document.cursor.scale, new: scale, coalesceKey: "cursor-scale"),
                on: &document)
        }
        #expect(document.cursor.scale == 2.5)
        #expect(stack.undoDepth == 1)
        stack.undo(on: &document)
        #expect(document.cursor.scale == 1)
    }

    @Test @MainActor func newEditInvalidatesRedo() {
        var stack = StudioCommandStack()
        var document = testDocument()
        stack.perform(
            StudioValueCommand(label: "A", keyPath: \.cursor.scale, old: 1, new: 2), on: &document)
        stack.undo(on: &document)
        #expect(stack.canRedo)
        stack.perform(
            StudioValueCommand(label: "B", keyPath: \.cursor.scale, old: 1, new: 3), on: &document)
        #expect(!stack.canRedo)
    }

    @Test @MainActor func depthLimitDropsOldest() {
        var stack = StudioCommandStack(depthLimit: 2)
        var document = testDocument()
        for scale in [2.0, 3.0, 4.0] {
            stack.perform(
                StudioValueCommand(
                    label: "S", keyPath: \.cursor.scale, old: document.cursor.scale, new: scale),
                on: &document)
        }
        #expect(stack.undoDepth == 2)
    }
}

@Suite struct StudioModelEditTests {
    @Test @MainActor func nativeUndoRedoRegistersItsInverseSynchronously() {
        let model = testModel()
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.set(\.blur.intensity, to: 0.5, label: "Blur", coalesceKey: "blur")
        manager.endUndoGrouping()
        manager.undo()
        #expect(model.document.blur.intensity == 0, "VED-02: native Undo must finish before returning")
        #expect(manager.canRedo)
        manager.redo()
        #expect(model.document.blur.intensity == 0.5)
    }

    @Test @MainActor func savingDoesNotDiscardTheEditHistory() {
        let model = testModel()
        model.set(\.blur.intensity, to: 0.5, label: "Blur")
        model.markSaved()
        #expect(!model.isDirty)
        #expect(model.canUndo)
        model.undo()
        #expect(model.document.blur.intensity == 0)
        #expect(model.isDirty)
        model.redo()
        #expect(!model.isDirty)
    }

    @Test @MainActor func setSkipsIdentityEdits() {
        let model = testModel()
        model.set(\.cursor.scale, to: 1, label: "Cursor size")
        #expect(!model.canUndo)
        model.set(\.cursor.scale, to: 2, label: "Cursor size")
        #expect(model.canUndo)
        #expect(model.isDirty)
    }

    @Test @MainActor func undoRedoCoverEveryDecisionType() {
        let model = testModel()
        let initial = model.document
        model.set(\.cursor.scale, to: 2, label: "cursor")
        model.set(\.clicks.enabled, to: false, label: "clicks")
        model.set(\.keys.visible, to: true, label: "keys")
        model.set(\.camera, to: CameraEditDecision(), label: "camera")
        model.set(\.blur.intensity, to: 0.5, label: "blur")
        model.set(\.audio.micMuted, to: true, label: "audio")
        model.set(\.audio.mono, to: true, label: "mono")
        #expect(model.document.audio.mono)
        for _ in 0..<7 {
            model.undo()
        }
        #expect(model.document == initial)
        for _ in 0..<7 {
            model.redo()
        }
        #expect(model.document.audio.mono)
        #expect(model.document.camera != nil)
    }

    @Test @MainActor func splitCutTrimFlowThroughTheStack() {
        let model = testModel()
        model.seek(to: 4)
        model.splitAtPlayhead()
        #expect(model.segments.count == 2)
        model.undo()
        #expect(model.segments.count == 1)
        model.redo()
        #expect(model.segments.count == 2)
        let first = model.segments[0]
        model.trimSegment(id: first.id, edge: .end, to: 2, coalesceKey: "trim-test")
        #expect(model.timelineDuration == 8)
        model.undo()
        #expect(model.timelineDuration == 10)
    }

    @Test @MainActor func editsSnapToTheFrameGrid() {
        let model = testModel()
        model.seek(to: 4.05)
        model.splitAtPlayhead()
        #expect(model.segments.count == 2)
        // 4.05 at 30fps snaps down to frame 121 (4.0333…).
        #expect(abs(model.segments[0].sourceEnd - 121 / 30) < 0.000_001)
        let first = model.segments[0]
        // A sub-frame trim is a no-op: no undo step for stillness.
        model.trimSegment(id: first.id, edge: .end, to: 4.04, coalesceKey: "trim-snap")
        #expect(model.segments[0].sourceEnd == first.sourceEnd)
        model.trimSegment(id: first.id, edge: .end, to: 2.09, coalesceKey: "trim-snap")
        #expect(abs(model.segments[0].sourceEnd - 62 / 30) < 0.000_001)
    }

    @Test @MainActor func cutSelectionRemovesRange() {
        let model = testModel()
        model.selection = 2..<4
        model.cutSelection()
        #expect(model.timelineDuration == 8)
        #expect(model.selection == nil)
        model.undo()
        #expect(model.timelineDuration == 10)
    }

    @Test @MainActor func selectionToTheVeryEndStillCuts() {
        // VED-02: `sourceTime(at:)` returns nil at exactly the total
        // duration, so dragging a selection to the end used to be a
        // silent no-op. The tail must be cuttable.
        let model = testModel()
        model.selectTimelineRange(8..<10)
        #expect(model.selection == 8..<10)
        model.cutSelection()
        #expect(
            abs(model.timelineDuration - 8) < 0.000_001,
            "a selection ending at timelineDuration must cut the tail")
    }

    @Test @MainActor func timelineRangeSelectionClamps() {
        let model = testModel()
        model.selectTimelineRange(-5..<99)
        #expect(model.selection == 0..<10)
        model.selectTimelineRange(3..<3.0002)
        #expect(model.selection == 0..<10, "a sub-millisecond range is rejected, not stored")
    }

    @Test @MainActor func previewJournalCarriesCursorSmoothing() {
        // VED-04 parity: the preview journal must run the same
        // smoothing the export captures, or the slider changes
        // nothing the user sees.
        let jitter = JournalEvent(kind: .cursor, outputTime: 0, x: 0, y: 0)
        var jittered = jitter
        jittered.x = 500
        let journal = EventJournal(
            document: EventJournalDocument(events: [jitter, jittered, jitter]))
        let model = StudioDocumentModel(
            document: testDocument(), journal: journal,
            capabilities: StudioCapabilities(
                hasJournal: true, hasCamera: false, hasMic: false, hasSystemAudio: false,
                hasMixedAudio: false))
        // Without smoothing the preview journal is the raw journal.
        let raw = model.effectiveJournal(forPreview: model.document)
        #expect(raw.events.map(\.x) == journal.events.map(\.x))
        // With smoothing the spike is attenuated toward its neighbors.
        model.set(\.cursor.smoothing, to: 0.8, label: "smoothing")
        let smoothed = model.effectiveJournal(forPreview: model.document)
        let spike = smoothed.events[1].x ?? 0
        #expect(spike > 0 && spike < 500, "spike must be pulled down, got \(spike)")
    }

    @Test @MainActor func smartZoomGeneratesUndoableKeys() {
        let model = testModel()
        model.generateSmartZoom()
        // Empty journal: no triggers, no keys — but the command ran.
        #expect(model.document.zoom.keys.isEmpty)
        model.addZoomKey(scale: 2)
        #expect(model.document.zoom.keys.count == 1)
        model.undo()
        #expect(model.document.zoom.keys.isEmpty)
        model.addZoomKey(scale: 2)
        model.clearZoom()
        #expect(model.document.zoom.keys.isEmpty)
        model.undo()
        #expect(model.document.zoom.keys.count == 1)
    }

    @Test @MainActor func transportClampsAndSteps() {
        let model = testModel()
        model.seek(to: 99)
        #expect(model.playhead == 10)
        model.seek(to: 5)
        model.step(byFrames: 1)
        #expect(abs(model.playhead - (5 + 1 / 30)) < 0.000_001)
        #expect(!model.isPlaying)
        model.play()
        #expect(model.isPlaying)
        model.pause()
        #expect(!model.isPlaying)
    }

    @Test @MainActor func saveClearsDirtyThroughCallback() {
        let model = testModel()
        var saved: StudioProjectDocument?
        model.onSave = { saved = $0 }
        model.set(\.cursor.scale, to: 2, label: "cursor")
        #expect(model.isDirty)
        model.save()
        #expect(saved?.cursor.scale == 2)
        #expect(!model.isDirty)
    }

    @Test @MainActor func saveReturnsFalseAndKeepsDirtyOnThrow() {
        let model = testModel()
        model.set(\.cursor.scale, to: 2, label: "cursor")
        model.onSave = { _ in throw OCError(code: .projectCorrupt) }
        #expect(model.save() == false)
        #expect(model.isDirty)
        #expect(model.presentedError != nil)
        model.onSave = { _ in }
        #expect(model.save() == true)
        #expect(!model.isDirty)
    }

    @Test @MainActor func trimSegmentClampsToSourceDurationAndFrameMinimum() {
        let model = testModel()
        let seg = model.segments[0]
        model.trimSegment(id: seg.id, edge: .end, to: 999, coalesceKey: "clamp-max")
        #expect(model.segments[0].sourceEnd == model.document.source.duration)
        model.trimSegment(id: seg.id, edge: .start, to: 10, coalesceKey: "clamp-min")
        #expect(model.segments.count == 1)
        #expect(model.segments[0].duration >= model.frameInterval - 0.000_001)
    }

    @Test @MainActor func trimUndoStepIsLabeledTrim() {
        let model = testModel()
        let first = model.segments[0]
        model.trimSegment(id: first.id, edge: .end, to: 9, coalesceKey: "trim-label")
        #expect(model.stack.undoLabel == StudioStrings.timelineTrim)
        #expect(model.stack.undoLabel != StudioStrings.timelineCut)
    }

    @Test @MainActor func nudgeTrimStepsExactFramesAndCoalesces() {
        let model = testModel()
        let first = model.segments[0]
        // One frame back from 10s at 30fps lands exactly on 299/30.
        model.nudgeTrim(id: first.id, edge: .end, byFrames: -1)
        #expect(abs(model.segments[0].sourceEnd - Double(299) / Double(30)) < 0.000_001)
        // Round trip restores the boundary; repeated nudges on one
        // handle coalesce into a single undo step.
        model.nudgeTrim(id: first.id, edge: .end, byFrames: 1)
        #expect(abs(model.segments[0].sourceEnd - 10) < 0.000_001)
        #expect(model.stack.undoDepth == 1)
        model.undo()
        #expect(abs(model.segments[0].sourceEnd - 10) < 0.000_001)
    }

    @Test @MainActor func nudgeTrimClampsAndIgnoresUnknownSegments() {
        let model = testModel()
        model.seek(to: 4)
        model.splitAtPlayhead()
        let first = model.segments[0]
        // Far past the neighbor gap clamps (or no-ops): the
        // boundary never crosses the next segment's start.
        model.nudgeTrim(id: first.id, edge: .end, byFrames: 300)
        #expect(model.segments[0].sourceEnd <= model.segments[1].sourceStart + 0.000_001)
        let depth = model.stack.undoDepth
        model.nudgeTrim(id: UUID(), edge: .end, byFrames: 1)
        model.nudgeTrim(id: first.id, edge: .end, byFrames: 0)
        #expect(model.stack.undoDepth == depth)
    }

    @Test @MainActor func requestExportPresentsAWiredIndependentOperation() {
        let model = testModel()
        var presented: StudioExportModel?
        model.onPresentExport = { presented = $0 }
        model.requestExport()
        #expect(model.exportModel != nil)
        #expect(presented === model.exportModel)
    }
}

@Suite struct StudioExportErrorTests {
    @MainActor
    private func runFailingExport(with error: Error) async -> StudioExportModel {
        let export = StudioExportModel()
        export.destination = URL(fileURLWithPath: "/tmp/studio-export-test.mp4")
        export.onExport = { _, _, _, _ in throw error }
        export.start()
        for _ in 0..<200 where export.isExporting {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return export
    }

    @Test @MainActor func failurePresentsAlertAndInlineMessage() async throws {
        let export = await runFailingExport(
            with: OCError(code: .studioExportFailed, recovery: .retry))
        #expect(!export.isExporting)
        #expect(!export.isFinished)
        #expect(export.errorMessage != nil)
        let presented = try #require(export.presentedError)
        #expect(presented.id == "OC-STU-005")
        #expect(presented.recovery == .retry)
    }

    @Test @MainActor func cancelStaysSilent() async {
        let export = await runFailingExport(with: OCError(code: .studioExportCancelled))
        #expect(!export.isExporting)
        #expect(export.errorMessage == nil)
        #expect(export.presentedError == nil)
    }

    @Test @MainActor func unknownFailureMapsToExportFailed() async {
        let export = await runFailingExport(
            with: NSError(domain: "test", code: 1))
        #expect(export.errorMessage == StudioStrings.exportFailed)
        #expect(export.presentedError?.id == "OC-STU-005")
    }
}

@Suite struct StudioStringsTests {
    @Test func catalogCoversEveryStudioKey() throws {
        let url = try #require(OCUIStudioBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in StudioStrings.allKeys {
            #expect(strings[key] != nil, "missing catalog key \(key)")
        }
        #expect(Set(strings.keys) == Set(StudioStrings.allKeys))
    }

    @Test func railSectionsCoverEveryInspector() {
        #expect(StudioInspectorSection.allCases.count == 7)
        #expect(Set(StudioInspectorSection.allCases.map { $0.title }).count == 7)
    }

    @Test func trimSourceDeltaScalesBySegmentRate() {
        let delta1x = StudioTimelineView.trimSourceDelta(
            translationWidth: 80, pointsPerSecond: 40, rate: 1.0)
        let delta2x = StudioTimelineView.trimSourceDelta(
            translationWidth: 80, pointsPerSecond: 40, rate: 2.0)
        #expect(abs(delta1x - 2.0) < 0.000_001)
        #expect(abs(delta2x - 4.0) < 0.000_001)
        #expect(StudioTimelineView.formatRate(2.0) == "2×")
        #expect(StudioTimelineView.formatRate(0.5) == "0.5×")
    }

    @Test @MainActor func setSegmentRateSupportsUndoRedoAndRemapsZoomKeys() {
        let model = testModel()
        let segID = model.segments[0].id
        model.addZoomKey(scale: 2.0)
        model.seek(to: 4.0)
        model.addZoomKey(scale: 1.5)
        model.setSegmentRate(id: segID, rate: 2.0)
        #expect(model.segments[0].rate == 2.0)
        #expect(abs(model.timelineDuration - 5.0) < 0.000_001)
        #expect(abs(model.document.zoom.keys[1].time - 2.0) < 0.000_001)
        model.undo()
        #expect(model.segments[0].rate == 1.0)
        #expect(abs(model.timelineDuration - 10.0) < 0.000_001)
        #expect(abs(model.document.zoom.keys[1].time - 4.0) < 0.000_001)
        model.redo()
        #expect(model.segments[0].rate == 2.0)
        #expect(abs(model.document.zoom.keys[1].time - 2.0) < 0.000_001)
    }

    @Test func timeReadoutFormatsSubSecondTenths() {
        #expect(StudioTimeReadout.formatTime(0.6, includeTenths: true) == "00:00.6")
        #expect(StudioTimeReadout.formatTime(0.75, includeTenths: true) == "00:00.8")
        #expect(StudioTimeReadout.formatTime(12.4, includeTenths: false) == "00:12")
    }
}
