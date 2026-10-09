import AppKit

/// Studio-window responder actions for the File/Studio menus.
/// Declared (never implemented) here so `#selector`
/// type-checks across the App/OCUIStudio module boundary; the
/// key Studio window implements them and a responder test pins
/// the names. `saveProjectDocument:` is shared with the editor
/// window under one File-menu Save item.
@objc private protocol StudioProjectActions {
    func saveProjectDocument(_ sender: Any?)
    func exportStudioMovie(_ sender: Any?)
    func splitStudioAtPlayhead(_ sender: Any?)
    func toggleStudioPlay(_ sender: Any?)
    func stepStudioBack(_ sender: Any?)
    func stepStudioForward(_ sender: Any?)
}

extension StatusMenuController {
    /// File-menu Save (shared with the editor window) and
    /// Export Movie for the key Studio window.
    func studioFileMenuItems() -> (save: NSMenuItem, exportMovie: NSMenuItem) {
        let save = NSMenuItem(
            title: OCAppStrings.save, action: #selector(StudioProjectActions.saveProjectDocument(_:)),
            keyEquivalent: "s")
        let exportMovie = NSMenuItem(
            title: OCAppStrings.exportMovie, action: #selector(StudioProjectActions.exportStudioMovie(_:)),
            keyEquivalent: "e")
        return (save, exportMovie)
    }

    /// Studio menu: timeline edits and transport for the key
    /// Studio window (disabled otherwise). Transport items carry
    /// no key equivalent on purpose: Space/arrows stay
    /// window-local single-key transport so focused Studio
    /// controls and text fields keep them.
    func buildStudioMenuItem() -> NSMenuItem {
        let studioMenuItem = NSMenuItem()
        let studioMenu = NSMenu(title: OCAppStrings.studioMenu)
        studioMenu.addItem(
            NSMenuItem(
                title: OCAppStrings.studioSplit,
                action: #selector(StudioProjectActions.splitStudioAtPlayhead(_:)), keyEquivalent: "b"))
        studioMenu.addItem(.separator())
        studioMenu.addItem(
            NSMenuItem(
                title: OCAppStrings.studioPlayPause,
                action: #selector(StudioProjectActions.toggleStudioPlay(_:)), keyEquivalent: ""))
        studioMenu.addItem(
            NSMenuItem(
                title: OCAppStrings.studioStepBack,
                action: #selector(StudioProjectActions.stepStudioBack(_:)), keyEquivalent: ""))
        studioMenu.addItem(
            NSMenuItem(
                title: OCAppStrings.studioStepForward,
                action: #selector(StudioProjectActions.stepStudioForward(_:)), keyEquivalent: ""))
        studioMenuItem.submenu = studioMenu
        return studioMenuItem
    }
}
