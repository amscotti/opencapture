import AppKit
import OCBackground
import OCCapture
import OCCore
import OCExport
import OCHistory
import OCHotkeys
import OCPlatform
import OCRecording
import OCSettings
import OCUIEditor
import OCUIHistory
import OCUIOverlay
import OCUISettings
import SwiftUI

/// Composition root: owns the status item, menus, services, and command
/// wiring. Only explicitly opened windows (Settings, onboarding) ever
/// activate the app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var onboardingController: OnboardingWindowController?
    private var settingsWindow: NSWindow?
    let commands = CommandCenter.standard()
    private var settingsWatcher: Task<Void, Never>?
    var setupTask: Task<Void, Never>?
    var terminationTask: Task<Void, Never>?
    private var hasLaunched = false
    private var pendingLaunchURLs: [URL] = []
    var menus: StatusMenuController?

    /// Service graph, built synchronously so the Settings scene can share
    /// the same instances. Async activation (load, refresh, register)
    /// happens in `setupServices()`.
    lazy var settingsStore = SettingsStore(backend: UserDefaultsSettingsBackend())
    private lazy var permissionService = PermissionService(backend: SystemPermissionBackend())
    private lazy var hotkeys = HotkeyController(
        registry: CarbonHotkeyRegistry(), store: SettingsHotkeyStore(settings: settingsStore))
    lazy var viewModel = SettingsViewModel(
        settings: settingsStore, permissionService: permissionService, hotkeys: hotkeys,
        login: SMAppServiceLaunchAtLogin(), eligibleHotkeys: commands.globallyEligibleActions)
    lazy var filesStore = JournaledFileStore(root: OCPaths.default().temp)
    lazy var historyStore = HistoryStore(root: OCPaths.default().history, files: filesStore)
    lazy var pinStore = PinStore(root: OCPaths.default().pins, files: filesStore)
    /// Pin fleet, created on the main actor during service setup.
    var pinManager: PinManager?
    var historyModel: HistoryBrowserModel?
    var historyWindowController: HistoryWindowController?
    let serviceProvider = ServiceProvider()
    lazy var session: SessionController = {
        let controller = SessionController(
            settings: settingsStore,
            permissions: permissionService,
            files: filesStore)
        controller.onAnnotateItem = { [weak self] item in
            self?.annotateCapture(item)
        }
        return controller
    }()

    /// Annotation editor documents. Shares the journaled file store
    /// with capture delivery, so staged leases and recovery snapshots
    /// live under one root.
    lazy var editorDocuments: EditorDocumentController = {
        let paths = OCPaths.default()
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
        let controller = EditorDocumentController(
            settings: settingsStore,
            pipeline: ExportPipeline(files: filesStore),
            recoveryDirectory: paths.temp.appendingPathComponent("editor-recovery", isDirectory: true),
            appVersion: version)
        controller.onOpenError = { AlertPresenter.show($0) }
        controller.screenSampler = AppScreenSampler(
            sampler: ScreenPixelSampler(capture: CaptureService(gateway: LiveSCKGateway())),
            displays: NSScreenDisplayProvider())
        return controller
    }()

    /// Studio documents. Workspace packages live under managed
    /// Projects/; history owns restorable copies separately.
    lazy var studioDocuments: StudioDocumentController = {
        let paths = OCPaths.default()
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
        return StudioDocumentController(
            workspace: paths.projects.appendingPathComponent("studio", isDirectory: true),
            appVersion: version)
    }()

    /// Shared model for the Settings scene. Same instance the delegate
    /// activates, so preferences never fork from the running services.
    var sharedModel: SettingsViewModel {
        viewModel
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        if runSmokeIfRequested() {
            return
        }
        guard ensureSingleInstance() else {
            return
        }
        do {
            try OCPaths.default().ensureDirectories()
        } catch {
            OCLog.app.error("managed directories unavailable: \(String(describing: error), privacy: .public)")
        }
        let menus = StatusMenuController(
            commands: commands,
            hotkeys: hotkeys,
            onCommand: { [weak self] action in
                self?.dispatchCommand(action, source: .menu)
            },
            onOpenRecent: { [weak self] path in
                // Same funnel as Finder double-click.
                self?.application(NSApplication.shared, open: [URL(fileURLWithPath: path)])
            },
            onClearRecent: { [weak self] in
                Task { [weak self] in try? await self?.settingsStore.update { $0.recentProjects = [] } }
            })
        menus.build()
        self.menus = menus
        // Set servicesProvider and wire callbacks synchronously so cold-launch
        // Services calls are never dropped before setupServices() finishes.
        wireServices()
        hasLaunched = true
        setupTask = Task { [weak self] in
            await self?.setupServices()
        }
        if !pendingLaunchURLs.isEmpty {
            let queued = pendingLaunchURLs
            pendingLaunchURLs = []
            routeIncomingURLs(queued)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        shouldTerminateApplication(sender)
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        settingsWatcher?.cancel()
        hotkeys.shutdown()
    }

    /// Reopen (Spotlight relaunch, clicking the app) opens Settings — the
    /// recovery path when the menu-bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        _ = sender
        _ = flag
        openSettings()
        return true
    }

    /// Re-check permissions and login state whenever the app activates.
    func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification
        Task {
            await viewModel.refreshAll()
        }
    }

    // MARK: - Smoke harness

    /// Runs the Debug-only capture smoke harness when requested and
    /// reports whether normal launch should be skipped.
    private func runSmokeIfRequested() -> Bool {
        #if DEBUG
            let args = CommandLine.arguments
            let harnesses: [(String, @MainActor (URL) async -> Int32)] = [
                (WorkflowSmoke.argument, { await WorkflowSmoke.run(resultDir: $0) }),
                (CaptureSmoke.argument, { await CaptureSmoke.run(resultDir: $0) }),
                (RecordSmoke.argument, { await RecordSmoke.run(resultDir: $0) }),
                (ScrollSmoke.argument, { await ScrollSmoke.run(resultDir: $0) }),
                (ReconcileSmoke.argument, { await ReconcileSmoke.run(recordDir: $0) }),
            ]
            for (argument, run) in harnesses {
                guard let flag = args.firstIndex(of: argument), flag + 1 < args.count else { continue }
                let dir = URL(fileURLWithPath: args[flag + 1], isDirectory: true)
                Task {
                    Foundation.exit(await run(dir))
                }
                return true
            }
            return false
        #else
            return false
        #endif
    }

    // MARK: - Services

    /// Files the Finder hands us (double-click, Open With, dropped on
    /// the Dock icon) route through the editor's import router — the
    /// single funnel for images and project packages. Local
    /// `opencapture://` command URLs route to the URL dispatcher.
    func application(_ sender: NSApplication, open urls: [URL]) {
        _ = sender
        guard hasLaunched else {
            pendingLaunchURLs.append(contentsOf: urls)
            return
        }
        routeIncomingURLs(urls)
    }

    /// Secure state restoration is supported; transient surfaces
    /// (overlays, QAO, pins, history browser) opt out individually and
    /// restore from their own stores instead.
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        _ = app
        return true
    }

    /// Dispositions stranded recording staging at launch and surfaces
    /// recovered takes to the user instead of logging them away.
    private func runRecordingRecovery() async {
        let recovery = await RecordingReconciler.reconcile(stagingRoot: OCPaths.default().recordingsTemp)
        await RecordingReconciler.sweepPartialCommits(retainedRoot: OCPaths.default().sources)
        for disposition in recovery {
            OCLog.app.info(
                "recording recovery: \(String(describing: disposition), privacy: .public)")
        }
        // Recovered takes are real user output stranded by a crash;
        // surfacing them beats a log-only recovery (the guide promises
        // a visible report).
        let recoveredCount = recovery.filter {
            if case .recovered = $0 {
                return true
            }
            return false
        }.count
        if recoveredCount > 0 {
            let message =
                recoveredCount == 1
                ? OCAppStrings.recordingRecoveredOne
                : String(format: OCAppStrings.recordingRecoveredMany, recoveredCount)
            session.toastNearQAO(message, style: .warning)
        }
    }

    private func setupServices() async {
        await settingsStore.reload()
        if let loadError = await settingsStore.loadError {
            OCLog.app.error("settings load issue: \(String(describing: loadError), privacy: .public)")
        }
        // A forced kill during a capture can strand hidden desktop
        // icons; the journal restores them (or clears when the user
        // changed the state since).
        await LiveEnvironmentApplier.reconcile(store: EnvironmentJournalStore.default())
        // A forced kill during a recording can strand an entered
        // Focus; the exit shortcut restores it at next launch.
        await FocusBridge.reconcile(
            store: FocusBridgeJournalStore.default(),
            exitShortcutName: settingsStore.current().recording.focusExitShortcutName)
        // A forced kill can also strand staged recording bundles and
        // file stages; recovery dispositions them (final destinations
        // only ever hold complete files). Partial commit temporaries
        // in Sources are stale by definition at this point: the
        // single-instance guard means no recording is live.
        await runRecordingRecovery()
        let stranded = await filesStore.reconcileAbandonedStages()
        if stranded > 0 {
            OCLog.app.info("reconciled \(stranded, privacy: .public) abandoned file stages")
        }
        // The settings UI never imports the background engine; the app
        // injects the design listing it renders.
        viewModel.backgroundDesigns = BackgroundLibrary.allDesigns.map {
            BackgroundDesignChoice(id: $0.id, name: $0.name)
        }
        editorDocuments.reconcileRecovery()
        registerCommandHandlers()
        await wireWorkflow()
        wireStudio()
        hotkeys.onFire = { [weak self] action in
            guard let self else {
                return
            }
            self.dispatchCommand(action, source: .hotkey)
        }
        let failures = await hotkeys.activate(eligible: commands.globallyEligibleActions)
        for (action, error) in failures {
            OCLog.app.error(
                "hotkey activation failed: \(action.rawValue, privacy: .public) status=\(error.status, privacy: .public)"
            )
        }
        await viewModel.refreshAll()
        menus?.applyIconVisibility(hidden: viewModel.snapshot.menuBarIconHidden)
        let recents = viewModel.snapshot.recentProjects
        await MainActor.run { [weak self] in self?.menus?.updateRecentProjects(recents) }
        watchSettings()
        if !viewModel.snapshot.hasCompletedOnboarding {
            showOnboarding()
        }
    }

    // MARK: - Singleton

    /// Refuses a second instance: the running app already owns the status
    /// item and hotkeys. Returns false when this process must exit.
    private func ensureSingleInstance() -> Bool {
        let currentPID = NSRunningApplication.current.processIdentifier
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier && $0.processIdentifier != currentPID
        }
        if others.isEmpty {
            return true
        }
        OCLog.app.info("another instance is already running; terminating this launch")
        NSApplication.shared.terminate(nil)
        return false
    }
}

extension AppDelegate {
    fileprivate func watchSettings() {
        settingsWatcher?.cancel()
        let store = settingsStore
        settingsWatcher = Task { [weak self] in
            let stream = await store.changes()
            for await snapshot in stream {
                guard !Task.isCancelled else {
                    return
                }
                self?.menus?.applyIconVisibility(hidden: snapshot.menuBarIconHidden)
                self?.menus?.refreshShortcutTitles()
                let recents = snapshot.recentProjects
                let fresh = snapshot
                self?.session.qaoModel.autoCloseSeconds = fresh.qaoAutoCloseSeconds
                await self?.session.refreshQAO()
                await MainActor.run { [weak self] in
                    self?.menus?.updateRecentProjects(recents)
                    self?.refreshPinAppearance(fresh)
                }
            }
        }
    }

    // MARK: - Windows

    func openSettings() {
        // Host PreferencesRootView directly in an AppKit window so menu-bar
        // launches, onboarding, hotkeys, and `opencapture://settings` always
        // open the window reliably across macOS 14–26 (where SwiftUI's
        // `showSettingsWindow:` selector may return true or fail silently).
        if settingsWindow == nil {
            let host = NSHostingController(rootView: PreferencesRootView(model: viewModel))
            let window = NSWindow(contentViewController: host)
            window.title = "OpenCapture Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 760, height: 660))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func showOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(model: viewModel) { [weak self] in
                self?.openSettings()
            }
        }
        onboardingController?.show()
    }
}
