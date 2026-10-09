import AppKit
import Foundation
import OCCore
import OCRecording
import OCStudio
import Testing

@testable import OCUIStudio

private func actionTestDocument() -> StudioProjectDocument {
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
private func actionTestModel() -> StudioDocumentModel {
    StudioDocumentModel(
        document: actionTestDocument(),
        journal: EventJournal(document: EventJournalDocument(events: [])),
        capabilities: StudioCapabilities(
            hasJournal: true, hasCamera: true, hasMic: true, hasSystemAudio: true, hasMixedAudio: false))
}

@MainActor
private func actionTestWindow(model: StudioDocumentModel) -> StudioWindow {
    let window = StudioWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.studioModel = model
    return window
}

/// File/Studio-menu actions reach the key Studio window through
/// the responder chain. The App target references these selectors
/// through a private protocol; this suite pins the names on the
/// window side and proves each action drives the model.
@Suite struct StudioWindowActionTests {
    @Test @MainActor func windowRespondsToMenuActions() {
        let window = actionTestWindow(model: actionTestModel())
        #expect(window.responds(to: NSSelectorFromString("saveProjectDocument:")))
        #expect(window.responds(to: NSSelectorFromString("exportStudioMovie:")))
        #expect(window.responds(to: NSSelectorFromString("splitStudioAtPlayhead:")))
        #expect(window.responds(to: NSSelectorFromString("toggleStudioPlay:")))
        #expect(window.responds(to: NSSelectorFromString("stepStudioBack:")))
        #expect(window.responds(to: NSSelectorFromString("stepStudioForward:")))
    }

    @Test @MainActor func saveActionFiresSaveCallback() {
        let model = actionTestModel()
        var saved: StudioProjectDocument?
        model.onSave = { saved = $0 }
        model.set(\.cursor.scale, to: 2, label: "cursor")
        actionTestWindow(model: model).saveProjectDocument(nil)
        #expect(saved?.cursor.scale == 2)
        #expect(!model.isDirty)
    }

    @Test @MainActor func exportActionPresentsAnIndependentOperation() {
        let model = actionTestModel()
        var presented: StudioExportModel?
        model.onPresentExport = { presented = $0 }
        actionTestWindow(model: model).exportStudioMovie(nil)
        #expect(model.exportModel != nil)
        #expect(presented === model.exportModel)
    }

    @Test @MainActor func splitActionSplitsAtPlayhead() {
        let model = actionTestModel()
        model.seek(to: 4)
        actionTestWindow(model: model).splitStudioAtPlayhead(nil)
        #expect(model.segments.count == 2)
    }

    @Test @MainActor func transportActionsDrivePlayback() {
        let model = actionTestModel()
        let window = actionTestWindow(model: model)
        window.toggleStudioPlay(nil)
        #expect(model.isPlaying)
        window.toggleStudioPlay(nil)
        #expect(!model.isPlaying)
        model.seek(to: 5)
        window.stepStudioBack(nil)
        #expect(abs(model.playhead - (5 - 1 / 30)) < 0.000_001)
        window.stepStudioForward(nil)
        #expect(abs(model.playhead - 5) < 0.000_001)
    }
}
