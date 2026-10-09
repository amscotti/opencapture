#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCHistory
    import OCHotkeys
    import OCPlatform
    import OCSettings
    import OCUIHistory
    import OCUIOverlay
    import OCUISettings
    import SwiftUI

    private struct WorkflowLoginBackend: LaunchAtLoginBackend {
        func currentState() -> LaunchAtLoginState { .disabled }
        func setEnabled(_ enabled: Bool) throws {}
    }

    extension WorkflowSmoke {
        static func settingsCase() async -> CaseRecord {
            let store = SettingsStore(backend: InMemorySettingsBackend())
            let model = SettingsViewModel(
                settings: store, permissionService: PermissionService(backend: SystemPermissionBackend()),
                hotkeys: HotkeyController(
                    registry: CarbonHotkeyRegistry(), store: SettingsHotkeyStore(settings: store)),
                login: WorkflowLoginBackend(), eligibleHotkeys: CommandCenter.standard().globallyEligibleActions)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PreferencesRootView(model: model))
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            var completed = 0
            for pane in SettingsPane.allCases {
                model.requestedPane = pane
                await settle()
                if model.requestedPane == nil, window.contentView?.frame.height ?? 0 > 0 {
                    completed += 1
                }
            }
            return CaseRecord(
                name: "WF-04 settings-presentation", passed: completed == SettingsPane.allCases.count,
                details: "Displayed \(completed) settings panes through native layout cycles with isolated preferences")
        }

        static func pinHistoryCase(image: CGImage, display: DisplaySnapshot, resultDir: URL) async throws -> CaseRecord
        {
            let data = try ImageEncoder.encode(image, format: .png, quality: 1).data
            let files = JournaledFileStore(root: resultDir.appendingPathComponent("history-staging"))
            let history = HistoryStore(root: resultDir.appendingPathComponent("history"), files: files)
            let entry = try await history.record(
                HistoryDraft(
                    kind: .screenshot, displayName: "Fixture", filename: "Fixture.png",
                    asset: .image(data: data, image: image)))
            let browserModel = HistoryBrowserModel(actions: HistoryBrowserActions(reload: { await history.entries() }))
            let browser = HistoryWindowController(model: browserModel)
            browser.show()
            await settle()
            let browsed = browser.isVisible && browserModel.entries.contains { $0.id == entry.id }
            browser.hide()
            let store = PinStore(root: resultDir.appendingPathComponent("pins"), files: files)
            let manager = PinManager(store: store)
            let pin = try await manager.pin(
                pngData: data, name: "Fixture", pixelWidth: image.width, pixelHeight: image.height)
            await settle()
            await manager.toggleLock(id: pin.id)
            await history.delete(id: entry.id)
            let independent = await manager.imageData(id: pin.id) == data
            await manager.hideAll()
            let restored = PinManager(store: store)
            await restored.restoreAll(visibleFrames: [display.frame])
            let hidden = restored.visiblePinCount == 0 && restored.record(id: pin.id)?.locked == true
            await restored.showAll()
            await restored.unlockAll()
            await settle()
            let unlocked = restored.visiblePinCount == 1 && restored.record(id: pin.id)?.locked == false
            await restored.closeAll()
            await manager.closeAll()
            return CaseRecord(
                name: "HIST-01/PIN-01/03/05 native-history-pins", passed: browsed && independent && hidden && unlocked,
                details:
                    "Browsed history, pinned/locked, deleted history, restored hidden pins and unlocked via manager")
        }
    }
#endif
