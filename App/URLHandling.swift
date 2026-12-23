import AppKit
import Foundation
import OCCore
import OCPlatform
import OCSettings
import OCStudio

/// Local URL-command routing (WF-09) for the composition root: splits
/// incoming URLs into editor files and `opencapture://` commands,
/// honors the disable setting, parses through the shared validator,
/// and executes through the same session paths as menus. Recording
/// commands parse but report unavailable until the recording engine
/// ships.
extension AppDelegate {
    @MainActor
    func awaitSetup() async {
        await setupTask?.value
    }

    /// Splits Finder/open URLs (files) from local command URLs.
    func routeIncomingURLs(_ urls: [URL]) {
        var files: [URL] = []
        var commands: [URL] = []
        for url in urls {
            if url.scheme?.lowercased() == URLCommandScheme.scheme {
                commands.append(url)
            } else {
                files.append(url)
            }
        }
        // Studio packages route by envelope kind; everything else
        // keeps the editor's import router.
        let studio = files.filter { StudioStore.isStudioProject(url: $0) }
        let editor = files.filter { !StudioStore.isStudioProject(url: $0) }
        if !studio.isEmpty {
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                await self?.studioDocuments.open(urls: studio)
            }
        }
        if !editor.isEmpty {
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                await self?.editorDocuments.open(urls: editor)
            }
        }
        for url in commands {
            handleURLCommand(url)
        }
    }

    func handleURLCommand(_ url: URL) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await awaitSetup()
            let snapshot = await settingsStore.current()
            guard snapshot.urlsEnabled else {
                OCLog.app.info("ignoring local URL command: URL commands are disabled in settings")
                return
            }
            let panes = Set(SettingsPane.allCases.map { $0.rawValue })
            switch URLCommandParser.parse(url, settingsPanes: panes) {
            case .failure(let error):
                AlertPresenter.show(error.ocError)
            case .success(let command):
                await executeURLCommand(command)
            }
        }
    }

    @MainActor
    private func executeURLCommand(_ command: URLCommand) async {
        switch command {
        case .capture(let mode, let copy, let save, let region, let display):
            await session.urlCapture(
                mode: mode, region: region, display: display, copy: copy, save: save)
        case .allInOne:
            await session.startAllInOne()
        case .annotate(let file, let clipboard):
            await executeURLAnnotate(file: file, clipboard: clipboard)
        case .pin(let file):
            await session.pinFile(file.url)
        case .ocr(let source):
            await executeURLOCR(source: source)
        case .scroll, .history, .desktop, .settings, .record:
            await executeURLLibraryCommand(command)
        }
    }

    @MainActor
    private func executeURLAnnotate(file: URLLocalFile?, clipboard: Bool) async {
        if let file {
            if StudioStore.isStudioProject(url: file.url) {
                await studioDocuments.open(urls: [file.url])
            } else {
                await editorDocuments.open(urls: [file.url])
            }
        } else if clipboard {
            if !editorDocuments.openClipboardImage(), !editorDocuments.openClipboardMovie() {
                AlertPresenter.show(
                    OCError(code: .annotationInvalid, details: ["reason": "clipboard-empty"]))
            }
        }
    }

    @MainActor
    private func executeURLOCR(source: URLCommand.OCRSource) async {
        switch source {
        case .selection:
            await session.startTextCapture()
        case .clipboard:
            await session.textFromClipboard()
        case .file(let file):
            await session.textFromFileURL(file.url)
        }
    }

    @MainActor
    private func executeURLLibraryCommand(_ command: URLCommand) async {
        switch command {
        case .scroll(let mode, let direction, let speed):
            await urlScroll(mode: mode, direction: direction, speed: speed)
        case .history(let action):
            switch action {
            case .open:
                showHistory()
            case .restore(let id):
                await restoreHistoryEntry(id: id)
            }
        case .desktop(let enabled):
            try? await settingsStore.update { $0.excludeDesktopIcons = enabled }
        case .settings(let pane):
            if let pane, let target = SettingsPane(rawValue: pane) {
                viewModel.requestedPane = target
            }
            openSettings()
        case .record(let mode, let gif):
            await session.urlRecord(mode: mode, gif: gif)
        case .capture, .allInOne, .annotate, .pin, .ocr:
            break
        }
    }

    /// Applies URL scroll parameters as capture preferences, then
    /// starts scrolling capture through the normal selection flow.
    @MainActor
    private func urlScroll(
        mode: URLCommand.ScrollMode?, direction: URLCommand.ScrollDirection?, speed: Double?
    ) async {
        if mode != nil || direction != nil || speed != nil {
            try? await settingsStore.update { snapshot in
                if let mode {
                    snapshot.scrollMode = mode == .auto ? .automatic : .manual
                }
                if let direction {
                    snapshot.scrollDirection = direction == .horizontal ? .horizontal : .vertical
                }
                if let speed {
                    snapshot.scrollSpeed = speed
                }
            }
        }
        await session.startCapture(kind: .scroll)
    }

    @MainActor
    private func restoreHistoryEntry(id: UUID) async {
        guard let entry = await historyStore.entry(id: id) else {
            AlertPresenter.show(OCError(code: .historyNotFound))
            return
        }
        await session.historyRestore(entry: entry)
    }
}
