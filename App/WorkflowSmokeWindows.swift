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

    private struct WorkflowPermissionSnapshotBackend: PermissionBackend {
        func query(_ kind: PermissionKind) -> PermissionStatus {
            switch kind {
            case .screenRecording: return .requestNeeded
            case .microphone: return .denied
            case .camera: return .unavailable
            case .inputMonitoring: return .granted
            case .accessibility: return .requestNeeded
            }
        }

        func request(_ kind: PermissionKind) async -> PermissionStatus {
            query(kind)
        }
    }

    extension WorkflowSmoke {
        static func settingsCase(resultDir: URL) async -> CaseRecord {
            let store = SettingsStore(backend: InMemorySettingsBackend())
            let model = SettingsViewModel(
                settings: store, permissionService: PermissionService(backend: SystemPermissionBackend()),
                hotkeys: HotkeyController(
                    registry: CarbonHotkeyRegistry(), store: SettingsHotkeyStore(settings: store)),
                login: WorkflowLoginBackend(), eligibleHotkeys: CommandCenter.standard().globallyEligibleActions)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 660),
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
            model.requestedPane = .general
            for (appearance, scheme, label) in [
                (NSAppearance.Name.aqua, ColorScheme.light, "light"),
                (.darkAqua, .dark, "dark"),
            ] {
                window.appearance = NSAppearance(named: appearance)
                window.contentView = NSHostingView(
                    rootView: PreferencesRootView(model: model).environment(\.colorScheme, scheme))
                await settle()
                saveViewSnapshot(
                    window.contentView, to: resultDir.appendingPathComponent("settings-general-\(label).png"))
            }
            await saveOnboardingSnapshots(resultDir: resultDir)
            return CaseRecord(
                name: "WF-04 settings-presentation", passed: completed == SettingsPane.allCases.count,
                details: "Displayed \(completed) settings panes through native layout cycles with isolated preferences")
        }

        private static func saveOnboardingSnapshots(resultDir: URL) async {
            let store = SettingsStore(backend: InMemorySettingsBackend())
            let model = SettingsViewModel(
                settings: store,
                permissionService: PermissionService(backend: WorkflowPermissionSnapshotBackend()),
                hotkeys: HotkeyController(
                    registry: CarbonHotkeyRegistry(), store: SettingsHotkeyStore(settings: store)),
                login: WorkflowLoginBackend(), eligibleHotkeys: CommandCenter.standard().globallyEligibleActions)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            for (appearance, scheme, label) in [
                (NSAppearance.Name.aqua, ColorScheme.light, "light"),
                (.darkAqua, .dark, "dark"),
            ] {
                window.appearance = NSAppearance(named: appearance)
                window.contentView = NSHostingView(
                    rootView: OnboardingView(model: model).environment(\.colorScheme, scheme))
                await settle()
                saveViewSnapshot(
                    window.contentView, to: resultDir.appendingPathComponent("onboarding-\(label).png"))
            }
        }

        private static func saveViewSnapshot(_ view: NSView?, to url: URL) {
            guard let view, let foreground = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: foreground)
            let size = view.bounds.size
            let image = NSImage(size: size)
            image.lockFocus()
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: size).fill()
            }
            foreground.draw(in: NSRect(origin: .zero, size: size))
            image.unlockFocus()
            guard let tiff = image.tiffRepresentation,
                let bitmap = NSBitmapImageRep(data: tiff),
                let data = bitmap.representation(using: .png, properties: [:])
            else { return }
            try? data.write(to: url)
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
