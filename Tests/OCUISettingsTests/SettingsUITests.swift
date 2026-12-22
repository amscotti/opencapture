import AppKit
import Carbon
import Foundation
import OCCore
import OCHotkeys
import OCPlatform
import OCSettings
import OCUISettings
import Testing
import UniformTypeIdentifiers

private let showSettings = ActionID.showSettingsHotkey

private func binding(_ keyCode: Int, _ modifiers: HotkeyModifiers) -> Shortcut {
    Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
}

@MainActor
private final class FakeRegistry: HotkeyRegistry {
    var registered: [ActionID: Shortcut] = [:]
    var onFire: ((ActionID) -> Void)?

    func register(action: ActionID, shortcut: Shortcut) throws(HotkeyError) {
        registered[action] = shortcut
    }

    func unregister(action: ActionID) {
        registered[action] = nil
    }

    func unregisterAll() {
        registered = [:]
    }

    var registeredActions: [ActionID] {
        Array(registered.keys)
    }

    func checkAvailability(_ shortcut: Shortcut) -> HotkeyAvailability {
        .available
    }
}

private struct TestBindingStoreError: Error {}

private actor FakeBindingStore: HotkeyBindingStore {
    var saved: [ActionID: Shortcut] = [:]
    var saveError: (any Error)?

    func loadBindings() async -> [ActionID: Shortcut] {
        saved
    }

    func saveBindings(_ bindings: [ActionID: Shortcut]) async throws {
        if let saveError {
            throw saveError
        }
        saved = bindings
    }

    func setSaveError(_ error: (any Error)?) {
        saveError = error
    }
}

private struct FixedPermissions: PermissionBackend {
    var statuses: [PermissionKind: PermissionStatus]

    func query(_ kind: PermissionKind) -> PermissionStatus {
        statuses[kind] ?? .unknown
    }

    func request(_ kind: PermissionKind) async -> PermissionStatus {
        query(kind)
    }
}

private struct FakeLogin: LaunchAtLoginBackend {
    var state: LaunchAtLoginState = .disabled

    func currentState() -> LaunchAtLoginState {
        state
    }

    func setEnabled(_ enabled: Bool) throws {
        _ = enabled
    }
}

@MainActor
private func makeModel(
    permissions: [PermissionKind: PermissionStatus] = [:],
    login: LaunchAtLoginState = .disabled
) async -> SettingsViewModel {
    await makeModelWithStore(permissions: permissions, login: login).model
}

@MainActor
private func makeModelWithStore(
    permissions: [PermissionKind: PermissionStatus] = [:],
    login: LaunchAtLoginState = .disabled
) async -> (model: SettingsViewModel, store: FakeBindingStore) {
    let settings = SettingsStore(backend: InMemorySettingsBackend())
    let service = PermissionService(backend: FixedPermissions(statuses: permissions))
    let store = FakeBindingStore()
    let hotkeys = HotkeyController(registry: FakeRegistry(), store: store)
    let model = SettingsViewModel(
        settings: settings, permissionService: service, hotkeys: hotkeys,
        login: FakeLogin(state: login))
    return (model, store)
}

@Suite struct SettingsViewModelTests {
    @Test @MainActor func refreshLoadsEveryMirror() async {
        let model = await makeModel(permissions: [.screenRecording: .granted], login: .enabled)
        await model.refreshAll()
        #expect(model.snapshot == OCSettingsSnapshot.defaults)
        #expect(model.permissions?.captureReady == true)
        #expect(model.bindings.isEmpty)
        #expect(model.loginState == .enabled)
        #expect(model.eligibleHotkeys == [showSettings])
    }

    @Test @MainActor func generalTogglesPersist() async {
        let model = await makeModel()
        await model.setSoundsEnabled(false)
        #expect(model.snapshot.soundsEnabled == false)
        await model.setMenuBarIconHidden(true)
        #expect(model.snapshot.menuBarIconHidden == true)
        await model.setLaunchAtLogin(true)
        #expect(model.loginState == .disabled)
        // The fake backend never enables, so the persisted value follows the
        // observed state rather than the request.
        #expect(model.snapshot.launchAtLogin == false)
        #expect(model.presentedError == nil)
    }

    @Test @MainActor func rebindAppliedUpdatesBindingsAndNotice() async {
        let model = await makeModel()
        let shortcut = binding(kVK_ANSI_O, [.command, .shift])
        await model.rebind(action: showSettings, to: shortcut)
        #expect(model.bindings[showSettings] == shortcut)
        #expect(model.notices[showSettings]?.level == .success)
        await model.rebind(action: showSettings, to: nil)
        #expect(model.bindings[showSettings] == nil)
        #expect(model.notices[showSettings]?.level == .info)
    }

    @Test @MainActor func rebindRejectedKeepsStateAndWarns() async {
        let model = await makeModel()
        await model.rebind(action: showSettings, to: binding(kVK_ANSI_3, [.command, .shift]))
        #expect(model.bindings[showSettings] == nil)
        #expect(model.notices[showSettings]?.level == .warning)
        #expect(model.notices[showSettings]?.showsSystemSettingsLink == true)
    }

    @Test @MainActor func shortcutResetClearsBindings() async {
        let model = await makeModel()
        await model.rebind(action: showSettings, to: binding(kVK_ANSI_O, [.command, .shift]))
        await model.resetPane(.shortcuts)
        #expect(model.bindings.isEmpty)
        #expect(model.notices.isEmpty)
        #expect(model.presentedError == nil)
    }

    @Test @MainActor func rebindSaveFailureWarnsSessionOnly() async {
        let (model, store) = await makeModelWithStore()
        await store.setSaveError(TestBindingStoreError())
        let shortcut = binding(kVK_ANSI_O, [.command, .shift])
        await model.rebind(action: showSettings, to: shortcut)
        // Live but unpersisted: bindings mirror the live state while the
        // notice reports an error, never success.
        #expect(model.bindings[showSettings] == shortcut)
        #expect(model.notices[showSettings]?.level == .error)
    }

    @Test @MainActor func shortcutResetSaveFailurePresentsError() async {
        let (model, store) = await makeModelWithStore()
        await model.rebind(action: showSettings, to: binding(kVK_ANSI_O, [.command, .shift]))
        await store.setSaveError(TestBindingStoreError())
        await model.resetPane(.shortcuts)
        #expect(model.presentedError != nil)
        #expect(model.bindings.isEmpty)
    }

    @Test @MainActor func onboardingCompletesAndPermissionsRefresh() async {
        let model = await makeModel(permissions: [.screenRecording: .requestNeeded])
        await model.refreshAll()
        #expect(model.permissions?.status(.screenRecording) == .requestNeeded)
        await model.requestPermission(.screenRecording)
        #expect(model.permissions?.status(.screenRecording) == .requestNeeded)
        await model.completeOnboarding()
        #expect(model.snapshot.hasCompletedOnboarding == true)
    }

    @Test @MainActor func shortcutTitlesResolveKnownActions() {
        #expect(ShortcutTitles.title(for: showSettings) == OCUIStrings.showSettingsTitle)
        #expect(ShortcutTitles.title(for: .recordRestart) == OCUIStrings.recordRestartTitle)
        #expect(ShortcutTitles.title(for: .recordMuteMic) == OCUIStrings.recordMuteMicTitle)
        #expect(ShortcutTitles.title(for: .recordDiscard) == OCUIStrings.recordDiscardTitle)
        #expect(ShortcutTitles.title(for: .recordToggleCamera) == OCUIStrings.recordToggleCameraTitle)
        #expect(ShortcutTitles.title(for: .recordCameraFullscreen) == OCUIStrings.recordCameraFullscreenTitle)
        #expect(ShortcutTitles.title(for: ActionID("future.command")) == "future.command")
    }

    @Test @MainActor func permissionTextResolvesEveryKind() {
        var seenTitles = Set<String>()
        var seenWhys = Set<String>()
        for kind in PermissionKind.allCases {
            let title = PermissionCardText.title(for: kind)
            let why = PermissionCardText.why(for: kind)
            #expect(!title.isEmpty)
            #expect(title != kind.rawValue)
            #expect(!why.isEmpty)
            #expect(!PermissionCardText.symbol(for: kind).isEmpty)
            #expect(PermissionCardText.isRequired(for: kind) == (kind == .screenRecording))
            #expect(PermissionCardText.settingsPane(for: kind) == SystemSettingsPane.forPermission(kind))
            seenTitles.insert(title)
            seenWhys.insert(why)
        }
        #expect(seenTitles.count == PermissionKind.allCases.count)
        #expect(seenWhys.count == PermissionKind.allCases.count)
        let statuses: [PermissionStatus] = [.granted, .denied, .requestNeeded, .unknown, .unavailable]
        for status in statuses {
            #expect(!PermissionChipText.text(for: status).isEmpty)
            #expect(!PermissionChipText.symbol(for: status).isEmpty)
        }
    }

    @Test @MainActor func permissionDragPayloadExposesFileURL() {
        let bundleURL = URL(fileURLWithPath: "/Applications/OpenCapture.app")
        let provider = PermissionDragPayload.itemProvider(for: bundleURL)
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
    }

    @Test @MainActor func refreshPermissionsUpdatesOnlyPermissions() async {
        let model = await makeModel(permissions: [.screenRecording: .granted, .accessibility: .denied])
        await model.refreshPermissions()
        #expect(model.permissions?.status(.screenRecording) == .granted)
        #expect(model.permissions?.status(.accessibility) == .denied)
    }

    @Test @MainActor func errorRecoveryRoutesToMatchingSettingsPane() {
        #expect(
            SettingsViewModel.systemSettingsPane(forErrorID: OCError.Code.launchAtLoginFailed.rawValue)
                == .loginItems)
        #expect(
            SettingsViewModel.systemSettingsPane(forErrorID: OCError.Code.scrollDriverUnavailable.rawValue)
                == .accessibility)
        #expect(
            SettingsViewModel.systemSettingsPane(forErrorID: OCError.Code.capturePermissionDenied.rawValue)
                == .screenRecording)
    }
}

@Suite struct UISettingsCatalogTests {
    @Test func catalogCoversEveryKey() throws {
        let url = try #require(OCUISettingsBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in OCUIStrings.allKeys {
            let entry = try #require(strings[key] as? [String: Any], "missing catalog key \(key)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            let english = try #require(localizations["en"] as? [String: Any])
            let unit = try #require(english["stringUnit"] as? [String: Any])
            let value = try #require(unit["value"] as? String)
            #expect(!value.isEmpty)
        }
        // No orphan keys: the catalog holds exactly the referenced set.
        #expect(Set(strings.keys) == Set(OCUIStrings.allKeys))
    }
}

@Suite struct EditorToolTitleTests {
    @Test func everyToolHasANonFallbackTitle() {
        for tool in EditorToolID.allCases {
            let title = EditorToolTitles.title(for: tool)
            #expect(!title.isEmpty, "missing title for \(tool)")
            #expect(title != tool.rawValue, "title fallback hit for \(tool)")
        }
    }
}

@Suite struct EditorStyleTitleTests {
    @Test func everyStyleOptionHasANonFallbackTitle() {
        for raw in EditorStyleOptions.arrows {
            let title = EditorStyleTitles.arrowTitle(for: raw)
            #expect(!title.isEmpty, "missing arrow title for \(raw)")
            #expect(title != raw, "arrow title fallback hit for \(raw)")
        }
        for raw in EditorStyleOptions.texts {
            let title = EditorStyleTitles.textTitle(for: raw)
            #expect(!title.isEmpty, "missing text title for \(raw)")
            #expect(title != raw, "text title fallback hit for \(raw)")
        }
        for raw in EditorStyleOptions.counters {
            let title = EditorStyleTitles.counterTitle(for: raw)
            #expect(!title.isEmpty, "missing counter title for \(raw)")
            #expect(title != raw, "counter title fallback hit for \(raw)")
        }
    }

    @Test func unknownStyleIDsFallBackToRaw() {
        #expect(EditorStyleTitles.arrowTitle(for: "future") == "future")
        #expect(EditorStyleTitles.textTitle(for: "future") == "future")
        #expect(EditorStyleTitles.counterTitle(for: "future") == "future")
    }
}

@Suite struct BackgroundDesignTitleTests {
    @Test func knownDesignResolvesAndUnknownFallsBack() {
        let known = BackgroundDesignTitles.title(id: "solid-graphite", fallback: "Graphite")
        #expect(!known.isEmpty)
        #expect(BackgroundDesignTitles.title(id: "no-such-design", fallback: "Custom") == "Custom")
        let choice = BackgroundDesignChoice(id: "linear-dusk", name: "Dusk")
        #expect(!BackgroundDesignTitles.title(for: choice).isEmpty)
    }
}

@Suite struct RecorderAccessibilityTests {
    @Test @MainActor func recorderExposesLabelRoleAndValue() {
        let view = RecorderView()
        view.configure(
            display: "⌘⇧A", label: "Capture area", placeholder: "Record shortcut",
            recordingPrompt: "Press keys…",
            onCapture: { _ in })
        #expect(view.isAccessibilityElement())
        #expect(view.accessibilityRole() == .button)
        #expect(view.accessibilityLabel() == "Capture area: ⌘⇧A")
        #expect((view.accessibilityValue() as? String) == "⌘⇧A")
    }

    @Test @MainActor func recorderFallsBackToPlaceholder() {
        let view = RecorderView()
        view.configure(
            display: nil, label: "Capture area", placeholder: "Record shortcut",
            recordingPrompt: "Press keys…",
            onCapture: { _ in })
        #expect(view.accessibilityLabel() == "Capture area: Record shortcut")
    }

    @Test @MainActor func recorderMeetsHitTargetHeight() {
        let view = RecorderView()
        #expect(view.intrinsicContentSize.height == 28)
    }
}
