#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCAnnotation
    import OCCore
    import OCExport
    import OCSettings
    import OCUIEditor

    @objc private protocol WorkflowEditorActions {
        func saveProjectDocument(_ sender: Any?)
    }

    extension WorkflowSmoke {
        static func editorCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let (controller, package) = try await prepareEditor(image: image, resultDir: resultDir)
            let ready = await wait { controller.openDocumentCount == 1 }
            let name = package.deletingPathExtension().lastPathComponent
            guard ready, let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title == name }),
                let content = window.contentView,
                let canvas = await editorCanvas(in: content)
            else {
                throw OCError(code: .internalInvariant, details: ["case": "editor-canvas-not-ready"])
            }
            try mouse(
                .leftMouseDown, point: CGPoint(x: canvas.bounds.width * 0.2, y: canvas.bounds.height * 0.3),
                canvas: canvas)
            try mouse(
                .leftMouseDragged, point: CGPoint(x: canvas.bounds.width * 0.7, y: canvas.bounds.height * 0.6),
                canvas: canvas)
            try mouse(
                .leftMouseUp, point: CGPoint(x: canvas.bounds.width * 0.7, y: canvas.bounds.height * 0.6),
                canvas: canvas)
            let drawn = await wait { canvas.accessibilityChildren()?.count == 1 }
            window.undoManager?.undo()
            let undone = await wait { canvas.accessibilityChildren()?.isEmpty ?? true }
            window.undoManager?.redo()
            let redone = await wait { canvas.accessibilityChildren()?.count == 1 }
            let savedAction = NSApplication.shared.sendAction(
                #selector(WorkflowEditorActions.saveProjectDocument(_:)), to: window, from: nil)
            let saved = await wait { !window.isDocumentEdited }
            let reopened = try ProjectStore.open(url: package)
            let flattened = AnnotationRenderer.render(reopened.document)
            let validExport =
                try flattened.map { try ImageEncoder.encode($0, format: .png, quality: 1).byteCount > 0 } ?? false
            if saved { window.performClose(nil) } else { window.orderOut(nil) }
            let closed = await wait { controller.openDocumentCount == 0 }
            return CaseRecord(
                name: "ANN-01/02/16/18 native-editor-gesture",
                passed: drawn && undone && redone && savedAction && saved && closed
                    && reopened.document.objects.count == 1 && validExport,
                details:
                    "Native canvas drag added an arrow, Undo/Redo restored it, Save persisted editable content, close released ownership"
            )
        }

        private static func prepareEditor(image: CGImage, resultDir: URL) async throws -> (
            EditorDocumentController, URL
        ) {
            let package = resultDir.appendingPathComponent("editor-\(UUID().uuidString).ocproj", isDirectory: true)
            let project = LoadedProject(
                document: AnnotationDocument(baseImage: image),
                envelope: ProjectEnvelope(kind: .annotation, appVersion: "ui-fixture", payload: [:]),
                compatibility: .compatible)
            _ = try ProjectStore.save(project, to: package, appVersion: "ui-fixture")
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update { $0.defaultTool = .arrow }
            let controller = EditorDocumentController(
                settings: settings,
                pipeline: ExportPipeline(
                    files: JournaledFileStore(root: resultDir.appendingPathComponent("editor-staging"))),
                recoveryDirectory: resultDir.appendingPathComponent("editor-recovery"), appVersion: "ui-fixture")
            await controller.open(urls: [package])
            return (controller, package)
        }

        private static func editorCanvas(in content: NSView) async -> NSView? {
            for _ in 0..<100 {
                if let canvas = findCanvas(in: content) { return canvas }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return nil
        }

        private static func findCanvas(in view: NSView) -> NSView? {
            if view.accessibilityLabel() == EditorStrings.canvasLabel { return view }
            for child in view.subviews {
                if let found = findCanvas(in: child) { return found }
            }
            return nil
        }

        private static func mouse(_ type: NSEvent.EventType, point: CGPoint, canvas: NSView) throws {
            guard let window = canvas.window,
                let event = NSEvent.mouseEvent(
                    with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { throw OCError(code: .internalInvariant, details: ["case": "editor-pointer-event"]) }
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            case .leftMouseUp: canvas.mouseUp(with: event)
            default: break
            }
        }
    }
#endif
