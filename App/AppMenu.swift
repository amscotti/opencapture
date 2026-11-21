import AppKit
import OCCore
import OCHotkeys
import OCUIRecording

/// Editor-window responder actions for the File menu. Declared (never
/// implemented) here so `#selector` type-checks across the
/// App/OCUIEditor module boundary; the key editor window implements
/// them and a responder test pins the names.
@objc private protocol EditorProjectActions {
    func saveEditorProject(_ sender: Any?)
    func saveEditorProjectAs(_ sender: Any?)
    func exportEditorImage(_ sender: Any?)
    func pinEditorImage(_ sender: Any?)
    func printEditorImage(_ sender: Any?)
}

/// Owns the status item, its menu with live shortcut titles, and the
/// standard main menu. Menu actions route to the dispatcher callback.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var recentMenu: NSMenu?
    private var hideOverlaysItem: NSMenuItem?
    private let commands: CommandCenter
    private let hotkeys: HotkeyController
    private let onCommand: (ActionID) -> Void
    private let onOpenRecent: (String) -> Void
    private let onClearRecent: () -> Void
    /// Reports whether overlays are hidden, for the Hide/Show title.
    var overlaysHiddenProvider: () -> Bool = { false }
    /// Image files dropped on the menu-bar icon (pin entry point).
    var onPinFiles: (([URL]) -> Void)?
    private var dropDelegate: StatusItemDropDelegate?
    /// Cached recent-project paths for the Open Recent submenu.
    /// Written by `updateRecentProjects` (main thread only); read when
    /// the menu opens (main thread). Never read from the actor store
    /// synchronously.
    private var cachedRecentProjects: [String] = []

    init(
        commands: CommandCenter, hotkeys: HotkeyController, onCommand: @escaping (ActionID) -> Void,
        onOpenRecent: @escaping (String) -> Void = { _ in },
        onClearRecent: @escaping () -> Void = {}
    ) {
        self.commands = commands
        self.hotkeys = hotkeys
        self.onCommand = onCommand
        self.onOpenRecent = onOpenRecent
        self.onClearRecent = onClearRecent
    }

    /// Refreshes the Open Recent cache. Main thread only.
    func updateRecentProjects(_ paths: [String]) {
        dispatchPrecondition(condition: .onQueue(.main))
        cachedRecentProjects = paths
    }

    func build() {
        buildMainMenu()
        buildStatusItem()
    }

    func applyIconVisibility(hidden: Bool) {
        statusItem?.isVisible = !hidden
    }

    /// Shows the live recording elapsed time next to the menu-bar
    /// icon, or clears it back to the icon alone when nil.
    func setRecordingElapsed(_ seconds: Double?) {
        guard let item = statusItem, let button = item.button else {
            return
        }
        guard let seconds else {
            button.title = ""
            item.length = NSStatusItem.squareLength
            return
        }
        button.title = "● \(RecordingHUDFormat.elapsed(seconds))"
        button.font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize, weight: .regular)
        item.length = NSStatusItem.variableLength
    }

    func refreshShortcutTitles() {
        guard let menu = statusMenu else {
            return
        }
        let bindings = hotkeys.currentBindings()
        for item in menu.items {
            refreshItem(item, bindings: bindings)
        }
    }

    /// Refreshes live shortcut titles every time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu == statusMenu {
            refreshShortcutTitles()
            refreshHideOverlaysTitle()
        } else if menu == recentMenu {
            rebuildRecentMenu()
        }
    }

    /// The Hide/Show Overlays item tracks live hidden state.
    private func refreshHideOverlaysTitle() {
        let hidden = overlaysHiddenProvider()
        let base = hidden ? OCAppStrings.showOverlays : OCAppStrings.hideOverlays
        guard let item = hideOverlaysItem else {
            return
        }
        if let shortcut = hotkeys.currentBindings()[.hideOverlays] {
            item.title = "\(base)\t\(shortcut.displayString)"
        } else {
            item.title = base
        }
    }

    // MARK: - Private

    private func refreshItem(_ item: NSMenuItem, bindings: [ActionID: Shortcut]) {
        guard let rawValue = item.representedObject as? String else {
            return
        }
        let action = ActionID(rawValue: rawValue)
        guard let base = commands.metadata(for: action)?.title else {
            return
        }
        if let shortcut = bindings[action] {
            item.title = "\(base)\t\(shortcut.displayString)"
            if action == .showSettingsHotkey {
                item.toolTip = String(format: OCAppStrings.showSettingsBoundTip, shortcut.displayString)
            }
        } else {
            item.title = base
            if action == .showSettingsHotkey {
                item.toolTip = OCAppStrings.showSettingsUnboundTip
            }
        }
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "OpenCapture")
            image?.isTemplate = true
            button.image = image
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(commandItem(action: .captureArea, title: OCAppStrings.captureArea, keyEquivalent: ""))
        menu.addItem(commandItem(action: .captureWindow, title: OCAppStrings.captureWindow, keyEquivalent: ""))
        menu.addItem(commandItem(action: .captureDisplay, title: OCAppStrings.captureDisplay, keyEquivalent: ""))
        menu.addItem(commandItem(action: .captureScroll, title: OCAppStrings.captureScroll, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(
            commandItem(action: .captureAllInOne, title: OCAppStrings.captureAllInOne, keyEquivalent: ""))
        menu.addItem(commandItem(action: .captureRetake, title: OCAppStrings.captureRetake, keyEquivalent: ""))
        addRecordSection(to: menu)
        menu.addItem(commandItem(action: .textCapture, title: OCAppStrings.textCapture, keyEquivalent: ""))
        menu.addItem(commandItem(action: .textFromFile, title: OCAppStrings.textFromFile, keyEquivalent: ""))
        menu.addItem(
            commandItem(action: .textFromClipboard, title: OCAppStrings.textFromClipboard, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(commandItem(action: .focusOverlays, title: OCAppStrings.focusOverlays, keyEquivalent: ""))
        menu.addItem(commandItem(action: .restoreLastClosed, title: OCAppStrings.restoreLastClosed, keyEquivalent: ""))
        let hideItem = commandItem(action: .hideOverlays, title: OCAppStrings.hideOverlays, keyEquivalent: "")
        hideOverlaysItem = hideItem
        menu.addItem(hideItem)
        menu.addItem(
            commandItem(action: .annotateLastCapture, title: OCAppStrings.annotateLastCapture, keyEquivalent: ""))
        menu.addItem(commandItem(action: .openFile, title: OCAppStrings.openFile, keyEquivalent: "o"))
        menu.addItem(commandItem(action: .showHistory, title: OCAppStrings.showHistory, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(commandItem(action: .pinsShowAll, title: OCAppStrings.pinsShowAll, keyEquivalent: ""))
        menu.addItem(commandItem(action: .pinsHideAll, title: OCAppStrings.pinsHideAll, keyEquivalent: ""))
        menu.addItem(commandItem(action: .pinsUnlockAll, title: OCAppStrings.pinsUnlockAll, keyEquivalent: ""))
        menu.addItem(commandItem(action: .pinsCloseAll, title: OCAppStrings.pinsCloseAll, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(commandItem(action: .showSettingsHotkey, title: OCAppStrings.showSettings, keyEquivalent: ""))
        menu.addItem(commandItem(action: .openSettings, title: OCAppStrings.settings, keyEquivalent: ","))
        menu.addItem(commandItem(action: .showOnboarding, title: OCAppStrings.showOnboarding, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(commandItem(action: .about, title: OCAppStrings.about, keyEquivalent: ""))
        menu.addItem(commandItem(action: .quit, title: OCAppStrings.quit, keyEquivalent: "q"))
        statusMenu = menu
        item.menu = menu
        statusItem = item
        registerIconDrop(on: item)
    }

    /// Registers image-file drops on the menu-bar icon (pin entry
    /// point). Only when the button window has no delegate yet: the
    /// status item's own behavior always wins over our drop target.
    private func registerIconDrop(on item: NSStatusItem) {
        guard let window = item.button?.window, window.delegate == nil else {
            OCLog.app.info("menu-bar drop unavailable: status window already has a delegate")
            return
        }
        let delegate = StatusItemDropDelegate { [weak self] urls in
            self?.onPinFiles?(urls)
        }
        window.registerForDraggedTypes([.fileURL])
        window.delegate = delegate
        dropDelegate = delegate
    }

    /// Record section: target entries plus transport. Restart and
    /// mic-mute stay hotkey/HUD-only; the menu shows entry,
    /// stop/pause, discard, and the camera toggles so every HUD
    /// action has a keyboard path.
    private func addRecordSection(to menu: NSMenu) {
        menu.addItem(.separator())
        menu.addItem(commandItem(action: .recordArea, title: OCAppStrings.recordArea, keyEquivalent: ""))
        menu.addItem(commandItem(action: .recordWindow, title: OCAppStrings.recordWindow, keyEquivalent: ""))
        menu.addItem(commandItem(action: .recordDisplay, title: OCAppStrings.recordDisplay, keyEquivalent: ""))
        menu.addItem(commandItem(action: .recordStop, title: OCAppStrings.recordStop, keyEquivalent: ""))
        menu.addItem(
            commandItem(action: .recordPauseResume, title: OCAppStrings.recordPauseResume, keyEquivalent: ""))
        // The menu mirrors every registered command (§3.4.12): without
        // these two items, restart and mute had no keyboard path at
        // all — the HUD is a non-activating panel Full Keyboard
        // Access cannot reach.
        menu.addItem(commandItem(action: .recordRestart, title: OCAppStrings.recordRestart, keyEquivalent: ""))
        menu.addItem(commandItem(action: .recordMuteMic, title: OCAppStrings.recordMuteMic, keyEquivalent: ""))
        menu.addItem(commandItem(action: .recordDiscard, title: OCAppStrings.recordDiscard, keyEquivalent: ""))
        menu.addItem(
            commandItem(action: .recordToggleCamera, title: OCAppStrings.recordToggleCamera, keyEquivalent: ""))
        menu.addItem(
            commandItem(
                action: .recordCameraFullscreen, title: OCAppStrings.recordCameraFullscreen, keyEquivalent: ""))
        menu.addItem(.separator())
    }

    private func commandItem(action: ActionID, title: String, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(menuCommand(_:)), keyEquivalent: keyEquivalent)
        item.target = self
        item.representedObject = action.rawValue
        if let metadata = commands.metadata(for: action) {
            item.isEnabled = metadata.enabled
            item.toolTip = metadata.disabledReason
        }
        return item
    }

    @objc private func menuCommand(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String else {
            return
        }
        onCommand(ActionID(rawValue: rawValue))
    }

    private func rebuildRecentMenu() {
        guard let recent = recentMenu else {
            return
        }
        recent.removeAllItems()
        let paths = cachedRecentProjects
        if paths.isEmpty {
            let empty = NSMenuItem(title: OCAppStrings.noRecentProjects, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recent.addItem(empty)
            return
        }
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let item = NSMenuItem(
                title: url.deletingPathExtension().lastPathComponent,
                action: #selector(openRecentItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            item.toolTip = path
            recent.addItem(item)
        }
        recent.addItem(.separator())
        let clear = NSMenuItem(
            title: OCAppStrings.clearRecent, action: #selector(clearRecentItems(_:)), keyEquivalent: "")
        clear.target = self
        recent.addItem(clear)
    }

    @objc private func openRecentItem(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else {
            return
        }
        onOpenRecent(path)
    }

    @objc private func clearRecentItems(_ sender: NSMenuItem) {
        _ = sender
        onClearRecent()
    }

}

extension StatusMenuController {
    private func buildFileMenuItem() -> NSMenuItem {
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: OCAppStrings.fileMenu)
        fileMenu.addItem(commandItem(action: .openFile, title: OCAppStrings.openFile, keyEquivalent: "o"))
        fileMenu.addItem(.separator())
        // Save/Export route through the responder chain to the key
        // document window; other windows leave them disabled. Save
        // is one item shared by editor and Studio windows.
        let studioItems = studioFileMenuItems()
        fileMenu.addItem(studioItems.save)
        let saveAsItem = NSMenuItem(
            title: OCAppStrings.saveAs, action: #selector(EditorProjectActions.saveEditorProjectAs(_:)),
            keyEquivalent: "")
        fileMenu.addItem(saveAsItem)
        let exportItem = NSMenuItem(
            title: OCAppStrings.exportImage, action: #selector(EditorProjectActions.exportEditorImage(_:)),
            keyEquivalent: "S")
        fileMenu.addItem(exportItem)
        fileMenu.addItem(studioItems.exportMovie)
        let pinItem = NSMenuItem(
            title: OCAppStrings.pinImage, action: #selector(EditorProjectActions.pinEditorImage(_:)),
            keyEquivalent: "")
        fileMenu.addItem(pinItem)
        let printItem = NSMenuItem(
            title: OCAppStrings.printImage, action: #selector(EditorProjectActions.printEditorImage(_:)),
            keyEquivalent: "p")
        fileMenu.addItem(printItem)
        fileMenu.addItem(.separator())
        let recentItem = NSMenuItem(title: OCAppStrings.openRecent, action: nil, keyEquivalent: "")
        let recent = NSMenu(title: OCAppStrings.openRecent)
        recent.delegate = self
        recentMenu = recent
        recentItem.submenu = recent
        fileMenu.addItem(recentItem)
        fileMenuItem.submenu = fileMenu
        return fileMenuItem
    }

    /// Standard app/edit/window menus. The app shows no menu bar
    /// (menu-bar utility), but windows still need key equivalents and
    /// the standard edit actions for text fields.
    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(commandItem(action: .about, title: OCAppStrings.about, keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(commandItem(action: .openSettings, title: OCAppStrings.settings, keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(commandItem(action: .quit, title: OCAppStrings.quit, keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        mainMenu.addItem(buildFileMenuItem())

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: OCAppStrings.editMenu)
        editMenu.addItem(editItem(title: OCAppStrings.undo, selector: Selector(("undo:")), key: "z"))
        editMenu.addItem(editItem(title: OCAppStrings.redo, selector: Selector(("redo:")), key: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(editItem(title: OCAppStrings.cut, selector: #selector(NSText.cut(_:)), key: "x"))
        editMenu.addItem(editItem(title: OCAppStrings.copy, selector: #selector(NSText.copy(_:)), key: "c"))
        editMenu.addItem(editItem(title: OCAppStrings.paste, selector: #selector(NSText.paste(_:)), key: "v"))
        editMenu.addItem(editItem(title: OCAppStrings.selectAll, selector: #selector(NSText.selectAll(_:)), key: "a"))
        editMenu.addItem(editItem(title: OCAppStrings.delete, selector: #selector(NSText.delete(_:)), key: ""))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        mainMenu.addItem(buildStudioMenuItem())

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: OCAppStrings.windowMenu)
        windowMenu.addItem(
            editItem(title: OCAppStrings.minimize, selector: #selector(NSWindow.miniaturize(_:)), key: "m"))
        windowMenu.addItem(editItem(title: OCAppStrings.zoom, selector: #selector(NSWindow.zoom(_:)), key: ""))
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            editItem(title: OCAppStrings.closeWindow, selector: #selector(NSWindow.performClose(_:)), key: "w"))
        windowMenu.addItem(
            editItem(
                title: OCAppStrings.bringAllToFront, selector: #selector(NSApplication.arrangeInFront(_:)), key: ""))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApplication.shared.mainMenu = mainMenu
        NSApplication.shared.windowsMenu = windowMenu
    }

    private func editItem(title: String, selector: Selector, key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: selector, keyEquivalent: key)
    }
}
