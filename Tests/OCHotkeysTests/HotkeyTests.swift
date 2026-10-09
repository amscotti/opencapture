import AppKit
import Carbon
import Foundation
import OCCore
import OCHotkeys
import Testing

private let showSettings = ActionID("app.showSettingsTest")
private let secondAction = ActionID("app.secondTest")

private func binding(_ keyCode: Int, _ modifiers: HotkeyModifiers) -> Shortcut {
    Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
}

@MainActor
private final class FakeRegistry: HotkeyRegistry {
    var registered: [ActionID: Shortcut] = [:]
    var failNextWith: HotkeyError?
    var failAllWith: HotkeyError?
    var onFire: ((ActionID) -> Void)?

    func register(action: ActionID, shortcut: Shortcut) throws(HotkeyError) {
        if let error = failNextWith {
            failNextWith = nil
            throw error
        }
        if let error = failAllWith {
            throw error
        }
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
        registered.values.contains(shortcut)
            ? .occupied(status: OSStatus(eventHotKeyExistsErr)) : .available
    }
}

private struct TestStoreError: Error, CustomStringConvertible {
    var description: String { "TestStoreError()" }
}

private actor FakeStore: HotkeyBindingStore {
    var saved: [ActionID: Shortcut] = [:]
    var saveCount = 0
    var saveError: (any Error)?

    func loadBindings() async -> [ActionID: Shortcut] {
        saved
    }

    func saveBindings(_ bindings: [ActionID: Shortcut]) async throws {
        if let saveError {
            throw saveError
        }
        saved = bindings
        saveCount += 1
    }
}

@Suite struct ShortcutValidationTests {
    @Test func unboundIsValid() {
        #expect(ShortcutValidator.validate(nil, action: showSettings, existing: [:]) == .valid)
    }

    @Test func policyRequiresCommandOrControl() {
        let shiftOnly = binding(kVK_ANSI_A, [.shift])
        #expect(
            ShortcutValidator.validate(shiftOnly, action: showSettings, existing: [:])
                == .missingRequiredModifier)
        let optionOnly = binding(kVK_ANSI_A, [.option])
        #expect(
            ShortcutValidator.validate(optionOnly, action: showSettings, existing: [:])
                == .missingRequiredModifier)
        #expect(
            ShortcutValidator.validate(binding(kVK_ANSI_A, [.command]), action: showSettings, existing: [:])
                == .valid)
        #expect(
            ShortcutValidator.validate(binding(kVK_ANSI_A, [.control]), action: showSettings, existing: [:])
                == .valid)
    }

    @Test func knownSystemShortcutsAreFlagged() {
        for entry in KnownReservedShortcuts.all {
            let result = ShortcutValidator.validate(entry.shortcut, action: showSettings, existing: [:])
            #expect(result == .reservedSystem(shortcutID: entry.id))
        }
        // The screenshot trio that users most often request is covered.
        #expect(KnownReservedShortcuts.id(matching: binding(kVK_ANSI_3, [.command, .shift])) != nil)
        #expect(KnownReservedShortcuts.id(matching: binding(kVK_ANSI_4, [.command, .shift])) != nil)
        #expect(KnownReservedShortcuts.id(matching: binding(kVK_ANSI_5, [.command, .shift])) != nil)
    }

    @Test func ownDuplicatesAreFlagged() {
        let taken = binding(kVK_ANSI_O, [.command, .shift])
        let result = ShortcutValidator.validate(
            taken, action: secondAction, existing: [showSettings: taken])
        #expect(result == .duplicateOf(action: showSettings))
        // Re-confirming the same action's own binding is fine.
        #expect(
            ShortcutValidator.validate(taken, action: showSettings, existing: [showSettings: taken])
                == .valid)
    }

    @Test func functionKeysValidate() {
        #expect(
            ShortcutValidator.validate(binding(kVK_F5, [.command]), action: showSettings, existing: [:])
                == .valid)
        #expect(
            ShortcutValidator.validate(binding(kVK_F19, [.command, .control]), action: showSettings, existing: [:])
                == .valid)
    }
}

@Suite struct ShortcutDisplayTests {
    @Test func modifierOrderIsCanonical() {
        let shortcut = binding(kVK_ANSI_A, [.command, .shift, .option, .control])
        #expect(shortcut.displayString.hasPrefix("⌃⌥⇧⌘"))
    }

    @Test func fixedNamesCoverFunctionAndSpecialKeys() {
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_F1)) == "F1")
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_F19)) == "F19")
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_Space)) == "Space")
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_Return)) == "↩")
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_Escape)) == "⎋")
        #expect(ShortcutGlyphs.fixedName(for: UInt32(kVK_LeftArrow)) == "←")
    }

    @Test func printableKeyResolvesThroughLayout() {
        // US ABC layout maps keycode 0 to A; other layouts resolve to their
        // own glyph. Either way the lookup must return a non-empty string.
        let glyph = ShortcutGlyphs.name(for: UInt32(kVK_ANSI_A))
        #expect(glyph?.isEmpty == false)
    }

    @Test func concurrentLayoutLookupsDoNotCrash() async {
        // TIS keyboard APIs abort under concurrent use; the lookup
        // serializes them. Fifty parallel lookups must all complete.
        await withTaskGroup(of: String?.self) { group in
            for _ in 0..<50 {
                group.addTask {
                    ShortcutGlyphs.name(for: UInt32(kVK_ANSI_A))
                }
            }
            var count = 0
            for await glyph in group {
                count += 1
                #expect(glyph?.isEmpty == false)
            }
            #expect(count == 50)
        }
    }

    @Test func appKitFlagConversionDropsExtras() {
        let flags: NSEvent.ModifierFlags = [.command, .capsLock, .numericPad, .function]
        #expect(HotkeyModifiers(appKitFlags: flags) == [.command])
        #expect(HotkeyModifiers(appKitFlags: [.command]).displayString == "⌘")
    }

    @Test func keyEventInitializerRejectsUnusableEvents() throws {
        let noModifiers = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_A)))
        #expect(Shortcut(keyEvent: noModifiers) == nil)
        let keyUp = try #require(
            NSEvent.keyEvent(
                with: .keyUp, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_A)))
        #expect(Shortcut(keyEvent: keyUp) == nil)
        let down = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
                windowNumber: 0, context: nil, characters: "A", charactersIgnoringModifiers: "A",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_A)))
        let shortcut = Shortcut(keyEvent: down)
        #expect(shortcut?.keyCode == UInt32(kVK_ANSI_A))
        #expect(shortcut?.modifiers == [.command, .shift])
    }
}

@Suite struct HotkeyControllerTests {
    @Test @MainActor func rebindAppliesAndPersists() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        let shortcut = binding(kVK_ANSI_O, [.command, .shift])
        let outcome = await controller.rebind(action: showSettings, to: shortcut)
        #expect(outcome == .applied(previous: nil))
        #expect(registry.registered[showSettings] == shortcut)
        #expect(await store.saved[showSettings] == shortcut)
        #expect(await store.saveCount == 1)
    }

    @Test @MainActor func rejectedRebindTouchesNothing() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        let outcome = await controller.rebind(action: showSettings, to: binding(kVK_ANSI_3, [.command, .shift]))
        #expect(outcome == .rejected(.reservedSystem(shortcutID: "system.screenshot.save")))
        #expect(registry.registered.isEmpty)
        #expect(await store.saveCount == 0)
    }

    @Test @MainActor func failedRegistrationRestoresPrevious() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        let first = binding(kVK_ANSI_O, [.command, .shift])
        _ = await controller.rebind(action: showSettings, to: first)
        let conflict = HotkeyError(status: OSStatus(eventHotKeyExistsErr))
        registry.failNextWith = conflict
        let outcome = await controller.rebind(action: showSettings, to: binding(kVK_ANSI_P, [.command, .shift]))
        #expect(outcome == .registrationFailed(conflict, kept: first))
        #expect(registry.registered[showSettings] == first)
        #expect(await store.saved[showSettings] == first)
        #expect(await store.saveCount == 1)
    }

    @Test @MainActor func failedRollbackLeavesActionUnbound() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        let first = binding(kVK_ANSI_O, [.command, .shift])
        _ = await controller.rebind(action: showSettings, to: first)
        let conflict = HotkeyError(status: OSStatus(eventHotKeyExistsErr))
        registry.failAllWith = conflict
        let outcome = await controller.rebind(action: showSettings, to: binding(kVK_ANSI_P, [.command, .shift]))
        #expect(outcome == .registrationFailed(conflict, kept: nil))
        #expect(registry.registered[showSettings] == nil)
        #expect(controller.currentBindings()[showSettings] == nil)
        #expect(await store.saved[showSettings] == first)
    }

    @Test @MainActor func persistenceFailureReportsLiveBinding() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        await store.setSaveError(TestStoreError())
        let shortcut = binding(kVK_ANSI_O, [.command, .shift])
        let outcome = await controller.rebind(action: showSettings, to: shortcut)
        #expect(outcome == .persistenceFailed(details: "TestStoreError()", live: shortcut))
        // The binding is live but unpersisted; storage still holds prior state.
        #expect(registry.registered[showSettings] == shortcut)
        #expect(controller.currentBindings()[showSettings] == shortcut)
        #expect(await store.saved.isEmpty)
    }

    @Test @MainActor func resetAllReportsSaveErrors() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        _ = await controller.rebind(action: showSettings, to: binding(kVK_ANSI_O, [.command, .shift]))
        await store.setSaveError(TestStoreError())
        await #expect(throws: TestStoreError.self) {
            try await controller.resetAll()
        }
        #expect(registry.registered.isEmpty)
        #expect(controller.currentBindings().isEmpty)
    }

    @Test @MainActor func unbindClearsAndPersists() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        let controller = HotkeyController(registry: registry, store: store)
        _ = await controller.rebind(action: showSettings, to: binding(kVK_ANSI_O, [.command, .shift]))
        let outcome = await controller.rebind(action: showSettings, to: nil)
        #expect(outcome == .applied(previous: binding(kVK_ANSI_O, [.command, .shift])))
        #expect(registry.registered[showSettings] == nil)
        #expect(await store.saved[showSettings] == nil)
    }

    @Test @MainActor func activateRegistersPersistedBindings() async {
        let registry = FakeRegistry()
        let store = FakeStore()
        await store.setSaved([showSettings: binding(kVK_F19, [.command, .control])])
        let controller = HotkeyController(registry: registry, store: store)
        let failures = await controller.activate(eligible: [showSettings, secondAction])
        #expect(failures.isEmpty)
        #expect(registry.registered.count == 1)
        // Unpersisted eligible actions stay unbound.
        #expect(registry.registered[secondAction] == nil)
    }
}

extension FakeStore {
    func setSaved(_ bindings: [ActionID: Shortcut]) {
        saved = bindings
    }

    func setSaveError(_ error: (any Error)?) {
        saveError = error
    }
}

@Suite struct CarbonRegistryLiveTests {
    /// Obscure combination: F19 with all four modifiers. Registration must
    /// succeed on a clean session and release cleanly afterwards.
    @Test @MainActor func liveRegisterAndRelease() throws {
        let registry = CarbonHotkeyRegistry()
        let shortcut = binding(kVK_F19, [.command, .control, .option, .shift])
        try registry.register(action: showSettings, shortcut: shortcut)
        #expect(registry.registeredActions == [showSettings])
        #expect(registry.checkAvailability(shortcut) == .occupied(status: OSStatus(eventHotKeyExistsErr)))
        registry.unregister(action: showSettings)
        #expect(registry.registeredActions.isEmpty)
        #expect(registry.checkAvailability(shortcut) == .available)
    }

    @Test func hotkeyErrorInterpretsConfirmedCodes() {
        #expect(HotkeyError(status: -9878).meaning == .alreadyRegistered)
        #expect(HotkeyError(status: -50).meaning == .unknown)
    }
}
