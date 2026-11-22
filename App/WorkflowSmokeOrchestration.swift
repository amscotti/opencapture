#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCapture
    import OCCore
    import OCExport
    import OCHotkeys
    import OCPlatform
    import OCSettings
    import OCUIEditor
    import OCUIOverlay

    @objc private protocol WorkflowOrchestrationActions {
        func undo(_ sender: Any?)
        func redo(_ sender: Any?)
        func saveEditorProjectAs(_ sender: Any?)
        func saveProjectDocument(_ sender: Any?)
    }

    extension WorkflowSmoke {
        static func orchestrationCases(
            records: [CaseRecord], display: DisplaySnapshot, image: CGImage, resultDir: URL
        ) async throws -> [CaseRecord] {
            var completed = records
            try checkpoint("url-handling", records: completed, dir: resultDir)
            completed.append(try await urlHandlingCase(display: display, resultDir: resultDir))
            try checkpoint("app-menu-undo", records: completed, dir: resultDir)
            completed.append(try await appMenuUndoRedoCase(image: image, resultDir: resultDir))
            try checkpoint("service-handlers", records: completed, dir: resultDir)
            completed.append(try await serviceHandlersCase(display: display, image: image, resultDir: resultDir))
            return try await lifecycleCases(records: completed, image: image, resultDir: resultDir)
        }

        // MARK: - URLHandling

        private static func urlHandlingCase(
            display: DisplaySnapshot, resultDir: URL
        ) async throws -> CaseRecord {
            guard
                let areaURL = URL(string: "opencapture://capture?mode=area"),
                let negURL = URL(string: "opencapture://capture?x=-200&y=-120&width=160&height=90")
            else {
                throw OCError(code: .internalInvariant, details: ["case": "invalid-test-url"])
            }
            let panes = Set(SettingsPane.allCases.map(\.rawValue))
            let areaParsed = URLCommandParser.parse(areaURL, settingsPanes: panes)
            let negParsed = URLCommandParser.parse(negURL, settingsPanes: panes)
            guard
                case .success(.capture(let mode, _, _, _, _)) = areaParsed,
                case .success(.capture(_, _, _, let region, _)) = negParsed
            else {
                return CaseRecord(
                    name: "WF-09 url-handling-interactive-and-negative", passed: false,
                    details: "URLCommandParser failed to parse area or negative coordinate URL")
            }
            let negOK = region == URLCommand.Region(minX: -200, minY: -120, width: 160, height: 90)
            let session = try await makeURLCaptureSession(display: display, resultDir: resultDir)
            await session.urlCapture(mode: mode, region: nil, display: nil, copy: nil, save: nil)
            let presented = await wait { session.selection != nil }
            await session.cancelled()
            let idleAfterCancel = await wait { session.phase == .idle }
            return CaseRecord(
                name: "WF-09 url-handling-interactive-and-negative",
                passed: negOK && presented && idleAfterCancel,
                details: "Negative coords parsed=\(negOK); urlCapture presented=\(presented); idle=\(idleAfterCancel)")
        }

        private static func makeURLCaptureSession(
            display: DisplaySnapshot, resultDir: URL
        ) async throws -> SessionController {
            let snapshot = DisplaySnapshot(
                displayID: display.displayID, frame: display.frame, scale: 1, isMain: true)
            let fullImage = try fixtureImage(
                width: Int(display.frame.width), height: Int(display.frame.height))
            let shareable = ShareableDisplay(
                displayID: display.displayID,
                frameQuartzPoints: snapshot.quartzFrame(mainHeightPoints: display.frame.height).framePoints,
                pixelWidth: fullImage.width, pixelHeight: fullImage.height)
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update {
                $0.soundsEnabled = false
                $0.historyRetention = .off
                $0.qaoAutoCloseSeconds = nil
            }
            return SessionController(
                settings: settings,
                permissions: PermissionService(backend: WorkflowPermissionBackend()),
                capture: CaptureService(gateway: WorkflowCaptureGateway(display: shareable, image: fullImage)),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("url-staging")),
                displays: WorkflowDisplayProvider(snapshot: snapshot))
        }

        // MARK: - AppMenu Undo/Redo & Save As

        private static func appMenuUndoRedoCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let priorMainMenu = NSApplication.shared.mainMenu
            let priorWindowsMenu = NSApplication.shared.windowsMenu
            defer {
                NSApplication.shared.mainMenu = priorMainMenu
                NSApplication.shared.windowsMenu = priorWindowsMenu
            }
            let menuController = buildTestMainMenu()
            _ = menuController
            guard
                let mainMenu = NSApplication.shared.mainMenu,
                let undoItem = findMenuItem(
                    in: mainMenu, menuTitle: OCAppStrings.editMenu,
                    action: #selector(WorkflowOrchestrationActions.undo(_:))),
                let redoItem = findMenuItem(
                    in: mainMenu, menuTitle: OCAppStrings.editMenu,
                    action: #selector(WorkflowOrchestrationActions.redo(_:))),
                let saveAsItem = findMenuItem(
                    in: mainMenu, menuTitle: OCAppStrings.fileMenu,
                    action: #selector(WorkflowOrchestrationActions.saveEditorProjectAs(_:)))
            else {
                return CaseRecord(
                    name: "ANN-16/MENU responder-undo-redo-saveas", passed: false,
                    details: "MainMenu missing undo:/redo:/saveEditorProjectAs: items")
            }
            let passed = try await exerciseMenuUndoRedoOnEditor(
                image: image, resultDir: resultDir, undoItem: undoItem, redoItem: redoItem)
            return CaseRecord(
                name: "ANN-16/MENU responder-undo-redo-saveas",
                passed: saveAsItem.action != nil && passed,
                details: "Menu Edit Undo/Redo executed through responder chain; Save As menu selector verified")
        }

        private static func buildTestMainMenu() -> StatusMenuController {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let hotkeys = HotkeyController(
                registry: CarbonHotkeyRegistry(), store: SettingsHotkeyStore(settings: settings))
            let controller = StatusMenuController(
                commands: CommandCenter.standard(), hotkeys: hotkeys, onCommand: { _ in })
            controller.build()
            return controller
        }

        private static func exerciseMenuUndoRedoOnEditor(
            image: CGImage, resultDir: URL, undoItem: NSMenuItem, redoItem: NSMenuItem
        ) async throws -> Bool {
            guard let undoSelector = undoItem.action, let redoSelector = redoItem.action else {
                return false
            }
            let (controller, package) = try await prepareEditor(image: image, resultDir: resultDir)
            let ready = await wait { controller.openDocumentCount == 1 }
            let name = package.deletingPathExtension().lastPathComponent
            guard ready,
                let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title == name }),
                let content = window.contentView,
                let canvas = await editorCanvas(in: content)
            else {
                throw OCError(code: .internalInvariant, details: ["case": "menu-editor-not-ready"])
            }
            window.makeKeyAndOrderFront(nil)
            try mouse(.leftMouseDown, point: CGPoint(x: 40, y: 40), canvas: canvas)
            try mouse(.leftMouseDragged, point: CGPoint(x: 120, y: 90), canvas: canvas)
            try mouse(.leftMouseUp, point: CGPoint(x: 120, y: 90), canvas: canvas)
            let drawn = await wait { canvas.accessibilityChildren()?.count == 1 }
            let undoSent = NSApplication.shared.sendAction(undoSelector, to: nil, from: undoItem)
            let undone = await wait { canvas.accessibilityChildren()?.isEmpty ?? true }
            let redoSent = NSApplication.shared.sendAction(redoSelector, to: nil, from: redoItem)
            let redone = await wait { canvas.accessibilityChildren()?.count == 1 }
            _ = NSApplication.shared.sendAction(
                #selector(WorkflowOrchestrationActions.saveProjectDocument(_:)), to: window, from: nil)
            let saved = await wait { !window.isDocumentEdited }
            if saved { window.performClose(nil) } else { window.orderOut(nil) }
            let closed = await wait { controller.openDocumentCount == 0 }
            return drawn && undoSent && undone && redoSent && redone && closed
        }

        private static func findMenuItem(in menu: NSMenu, menuTitle: String, action: Selector) -> NSMenuItem? {
            guard let sub = menu.items.first(where: { $0.submenu?.title == menuTitle })?.submenu else {
                return nil
            }
            return sub.items.first { $0.action == action }
        }

        // MARK: - ServiceHandlers

        private static func serviceHandlersCase(
            display: DisplaySnapshot, image: CGImage, resultDir: URL
        ) async throws -> CaseRecord {
            let serviceDir = resultDir.appendingPathComponent("services", isDirectory: true)
            try? FileManager.default.removeItem(at: serviceDir)
            try FileManager.default.createDirectory(at: serviceDir, withIntermediateDirectories: true)
            let fileURL = serviceDir.appendingPathComponent("service-input.png")
            try ImageEncoder.encode(image, format: .png, quality: 1).data.write(to: fileURL)

            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update {
                $0.soundsEnabled = false
                $0.historyRetention = .off
            }
            let files = JournaledFileStore(root: serviceDir.appendingPathComponent("files"))
            let editor = EditorDocumentController(
                settings: settings, pipeline: ExportPipeline(files: files),
                recoveryDirectory: serviceDir.appendingPathComponent("recovery"), appVersion: "ui-smoke")
            let pins = PinManager(
                store: PinStore(root: serviceDir.appendingPathComponent("pins"), files: files))
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: WorkflowPermissionBackend()),
                files: files, displays: WorkflowDisplayProvider(snapshot: display))
            session.pinManager = pins

            let provider = wireServiceProvider(editor: editor, session: session)
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            pasteboard.writeObjects([fileURL as NSURL])
            var annotateErr: NSString?
            provider.annotateService(pasteboard, userData: nil, error: &annotateErr)
            var pinErr: NSString?
            provider.pinService(pasteboard, userData: nil, error: &pinErr)
            let opened = await wait { editor.openDocumentCount == 1 }
            let pinned = await wait { pins.visiblePinCount == 1 }
            for window in NSApplication.shared.windows where window.isVisible && window.title == "service-input" {
                window.orderOut(nil)
                window.performClose(nil)
            }
            await pins.closeAll()
            session.toast.hide()
            let closed = await wait { editor.openDocumentCount == 0 && pins.visiblePinCount == 0 }
            return CaseRecord(
                name: "IO-05 service-handlers",
                passed: annotateErr == nil && pinErr == nil && opened && pinned && closed,
                details: "annotateErr=\(annotateErr == nil) opened=\(opened) pinErr=\(pinErr == nil) pinned=\(pinned)")
        }

        private static func wireServiceProvider(
            editor: EditorDocumentController, session: SessionController
        ) -> ServiceProvider {
            let provider = ServiceProvider()
            provider.onAnnotateURLs = { urls in
                Task { @MainActor in await editor.open(urls: urls) }
            }
            provider.onPinURLs = { urls in
                Task { @MainActor in
                    for url in urls { await session.pinFile(url) }
                }
            }
            return provider
        }
    }
#endif
