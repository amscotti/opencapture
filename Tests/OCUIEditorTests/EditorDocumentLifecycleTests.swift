import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCExport
import OCSettings
import TestSupport
import Testing

@testable import OCUIEditor

@Suite(.serialized)
@MainActor
struct EditorDocumentLifecycleTests {
    @Test func repeatedCaptureRequestsShareOneEditableDocument() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = EditorDocumentController(
            settings: SettingsStore(backend: InMemorySettingsBackend()),
            pipeline: ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp"))),
            recoveryDirectory: root.appendingPathComponent("recovery"), appVersion: "test")
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let sourceID = UUID()
        for _ in 0..<5 { controller.openImage(image, name: "Capture", sourceID: sourceID) }
        try await wait { controller.openDocumentCount == 1 }
        defer { for window in controller.windows.values { window.window.orderOut(nil) } }
        #expect(controller.openDocumentCount == 1, "ANN-01/QAO-02: rapid Annotate requests must not create duplicates")
        let window = try #require(controller.windows.values.first)
        window.model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        controller.openImage(image, name: "Capture", sourceID: sourceID)
        try await wait { controller.openDocumentCount == 1 && controller.windows.values.first === window }
        #expect(controller.openDocumentCount == 1)
        #expect(controller.windows.values.first === window)
        #expect(window.model.document.objects.count == 1, "Repeated Annotate must preserve current edits")
    }

    @Test func firstProjectSaveKeepsExitsAndCloseOwnershipWired() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = SettingsStore(backend: InMemorySettingsBackend())
        let controller = EditorDocumentController(
            settings: settings,
            pipeline: ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp"))),
            recoveryDirectory: root.appendingPathComponent("recovery"), appVersion: "test")
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let sourceID = UUID()
        controller.openImage(image, name: "Fixture", sourceID: sourceID)
        try await wait { controller.openDocumentCount == 1 }
        let window = try #require(controller.windows.values.first)
        defer { window.window.orderOut(nil) }
        let destination = root.appendingPathComponent("Fixture.ocproj", isDirectory: true)
        // Supply the destination without a modal file picker, then use
        // the production Save exit from a transient capture document.
        window.model.markSaved(sourceURL: destination)
        window.model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        window.model.exits.onSaveProject()
        try await wait { FileManager.default.fileExists(atPath: destination.path) && !window.model.isDirty }
        #expect(controller.windows[destination.standardizedFileURL.path] === window)
        controller.openImage(image, name: "Fixture", sourceID: sourceID)
        await Task.yield()
        #expect(controller.openDocumentCount == 1, "ANN-18: a saved capture retains its editor identity")
        #expect(controller.windows[destination.standardizedFileURL.path] === window)
        let dragURL = window.model.exits.dragFileURL()
        #expect(dragURL != nil, "ANN-19: saving a project must not disconnect flattened drag-out")
        window.requestClose()
        try await wait { !window.window.isVisible }
        await Task.yield()
        #expect(controller.openDocumentCount == 0, "ANN-18: close must remove the re-keyed document")
        #expect(controller.dragFiles.isEmpty)
        #expect(controller.sourceDocuments.isEmpty, "Closing releases the capture-to-document alias")
        if let dragURL {
            #expect(!FileManager.default.fileExists(atPath: dragURL.path))
        }
        let reopened = try ProjectStore.open(url: destination)
        #expect(reopened.document.objects.count == 1)
    }

    @Test func distinctCapturesKeepDistinctDocuments() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = EditorDocumentController(
            settings: SettingsStore(backend: InMemorySettingsBackend()),
            pipeline: ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp"))),
            recoveryDirectory: root.appendingPathComponent("recovery"), appVersion: "test")
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        controller.openImage(image, name: "Capture", sourceID: UUID())
        controller.openImage(image, name: "Capture", sourceID: UUID())
        try await wait { controller.openDocumentCount == 2 }
        defer { for window in controller.windows.values { window.window.orderOut(nil) } }
        #expect(controller.openDocumentCount == 2, "ANN-01: different captures retain separate editable documents")
    }

    @Test func recoveringAndEditingReusesTheOriginalSnapshot() async throws {
        let root = try makeTemporaryTestDirectory(prefix: "editor-recovery")
        defer { removeTemporaryTestDirectory(root) }
        let recovery = root.appendingPathComponent("recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true)
        let snapshot = recovery.appendingPathComponent("original.ocproj", isDirectory: true)
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let project = LoadedProject(
            document: AnnotationDocument(baseImage: image),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]), compatibility: .compatible)
        _ = try ProjectStore.save(project, to: snapshot, appVersion: "test")
        let controller = EditorDocumentController(
            settings: SettingsStore(backend: InMemorySettingsBackend()),
            pipeline: ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp"))),
            recoveryDirectory: recovery, appVersion: "test")
        controller.reconcileRecovery()
        controller.reconcileRecovery()
        try await wait { controller.openDocumentCount == 1 }
        let window = try #require(controller.windows.values.first)
        defer { window.window.orderOut(nil) }
        window.model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        try await wait(timeoutMilliseconds: 6000) {
            (try? ProjectStore.open(url: snapshot).document.objects.count) == 1
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: recovery.path)
        #expect(names == ["original.ocproj"], "ANN-18: recovery must not fork a second snapshot on each crash")
        #expect(try ProjectStore.open(url: snapshot).document.objects.count == 1)
        window.model.markSaved(sourceURL: nil)
        window.requestClose()
        try await wait { controller.openDocumentCount == 0 }
        #expect(!FileManager.default.fileExists(atPath: snapshot.path))
    }

    private func wait(timeoutMilliseconds: Int = 1000, until predicate: () -> Bool) async throws {
        let iterations = max(timeoutMilliseconds / 10, 1)
        for _ in 0..<iterations {
            if predicate() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Editor lifecycle operation did not complete")
    }
}
