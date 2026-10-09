import OCCore
import OCHotkeys
import OCSettings

/// Persists hotkey bindings inside the settings snapshot's `hotkeys` map,
/// keyed by action raw value. Absent entries mean unbound.
struct SettingsHotkeyStore: HotkeyBindingStore {
    let settings: SettingsStore

    func loadBindings() async -> [ActionID: Shortcut] {
        let snapshot = await settings.current()
        var bindings: [ActionID: Shortcut] = [:]
        for (rawValue, stored) in snapshot.hotkeys {
            bindings[ActionID(rawValue: rawValue)] = Shortcut(
                keyCode: stored.keyCode, modifiers: HotkeyModifiers(rawValue: stored.modifiers))
        }
        return bindings
    }

    func saveBindings(_ bindings: [ActionID: Shortcut]) async throws {
        let stored = Dictionary(
            uniqueKeysWithValues: bindings.map { action, shortcut in
                (
                    action.rawValue,
                    StoredHotkey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.rawValue)
                )
            })
        try await settings.update { $0.hotkeys = stored }
    }
}
