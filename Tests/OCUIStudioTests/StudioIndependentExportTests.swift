import AppKit
import Foundation
import OCCore
import OCRecording
import OCStudio
import OCUIStudio
import Testing

@MainActor
private final class PendingStudioExport {
    var capturedScale: Double?
    private var continuation: CheckedContinuation<Void, Never>?

    func render(scale: Double) async -> StudioHardware.EncoderReport {
        capturedScale = scale
        await withCheckedContinuation { continuation = $0 }
        return StudioHardware.EncoderReport(codec: .h264, backend: .software)
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

@Suite(.serialized) @MainActor struct StudioIndependentExportTests {
    private func model() -> StudioDocumentModel {
        StudioDocumentModel(
            document: StudioProjectDocument(
                source: StudioSource(
                    kind: .flatImport, files: StudioSourceFiles(screen: "screen.mp4"),
                    width: 1280, height: 720, duration: 10, frameRate: 30),
                segments: [StudioSegment(sourceStart: 0, sourceEnd: 10)]),
            journal: EventJournal(document: EventJournalDocument(events: [])),
            capabilities: StudioCapabilities(
                hasJournal: false, hasCamera: false, hasMic: false, hasSystemAudio: false, hasMixedAudio: false))
    }

    @Test func exportInputsAreCapturedAtStartAndRemainIndependentOfEdits() async throws {
        let model = model()
        let pending = PendingStudioExport()
        model.exportPreparation = {
            let scale = model.document.cursor.scale
            return { _, _, _, _ in await pending.render(scale: scale) }
        }
        let export = model.makeExportModel()
        export.destination = URL(fileURLWithPath: "/tmp/immutable-export-fixture.mp4")
        export.start()
        model.set(\.cursor.scale, to: 2, label: "cursor")
        for _ in 0..<100 where pending.capturedScale == nil { await Task.yield() }
        #expect(
            pending.capturedScale == 1,
            "VED-08: capture the revision before an asynchronous task can observe later edits")
        #expect(model.document.cursor.scale == 2)
        model.requestExport()
        #expect(model.exportModel === export, "Repeated Export must retain the in-flight operation")
        pending.release()
        try await wait { !export.isExporting }
        #expect(export.isFinished)
    }

    @Test func independentControlsCanHideAndReopenWithoutCancellingTheOperation() async throws {
        let model = model()
        let pending = PendingStudioExport()
        let exports = StudioExportCoordinator()
        let controller = StudioWindowController(model: model, title: "Fixture", exports: exports)
        controller.show()
        defer { controller.window.orderOut(nil) }
        model.exportPreparation = {
            { _, _, _, _ in await pending.render(scale: 1) }
        }
        model.requestExport()
        let export = try #require(model.exportModel)
        let controls = try #require(exports.window(for: export.id))
        defer { controls.orderOut(nil) }
        #expect(controller.window.attachedSheet == nil)
        #expect(!controls.isSheet)
        export.destination = URL(fileURLWithPath: "/tmp/independent-export-fixture.mp4")
        export.start()
        try await wait { pending.capturedScale != nil }
        controls.close()
        #expect(export.isExporting)
        #expect(exports.operationCount == 1)
        model.set(\.cursor.scale, to: 2, label: "cursor")
        model.requestExport()
        #expect(exports.window(for: export.id) === controls)
        #expect(controls.isVisible)
        pending.release()
        try await wait { !export.isExporting }
        controls.close()
        #expect(exports.operationCount == 0)
    }

    private func wait(until predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Independent Studio export did not finish")
    }
}
