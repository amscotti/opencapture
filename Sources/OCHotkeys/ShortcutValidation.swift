import Carbon
import Foundation
import OCCore

/// Outcome of validating one candidate binding.
public enum ShortcutValidation: Sendable, Equatable {
    /// The binding may be registered (nil means unbound, which is valid).
    case valid
    /// Product policy requires command or control in every global binding.
    case missingRequiredModifier
    /// Collides with a known system-reserved shortcut. The list is not
    /// exhaustive: there is no API that enumerates every system or
    /// third-party reservation, so registration can still fail at runtime.
    case reservedSystem(shortcutID: String)
    /// Already used by another action in this app.
    case duplicateOf(action: ActionID)
}

/// Pure validation for candidate bindings: product policy, known system
/// reservations, and own-duplicate detection.
public enum ShortcutValidator {
    /// Validates `candidate` for `action` against `existing` bindings.
    public static func validate(
        _ candidate: Shortcut?,
        action: ActionID,
        existing: [ActionID: Shortcut]
    ) -> ShortcutValidation {
        guard let candidate else {
            return .valid
        }
        let modifiers = candidate.modifiers
        if !modifiers.contains(.command) && !modifiers.contains(.control) {
            return .missingRequiredModifier
        }
        if let reserved = KnownReservedShortcuts.id(matching: candidate) {
            return .reservedSystem(shortcutID: reserved)
        }
        if let owner = existing.first(where: { $0.key != action && $0.value == candidate })?.key {
            return .duplicateOf(action: owner)
        }
        return .valid
    }
}

/// Shortcuts reserved by macOS that we know about. This is a curated,
/// documented subset — not a complete query of the system.
public enum KnownReservedShortcuts {
    public struct Entry: Sendable {
        public let id: String
        public let shortcut: Shortcut
    }

    private static func binding(_ keyCode: Int, _ modifiers: HotkeyModifiers) -> Shortcut {
        Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
    }

    /// The known set. Each ID is stable for diagnostics and tests.
    public static let all: [Entry] = [
        Entry(id: "system.screenshot.save", shortcut: binding(kVK_ANSI_3, [.command, .shift])),
        Entry(id: "system.screenshot.copy", shortcut: binding(kVK_ANSI_4, [.command, .shift])),
        Entry(id: "system.screenshot.options", shortcut: binding(kVK_ANSI_5, [.command, .shift])),
        Entry(id: "system.spotlight", shortcut: binding(kVK_Space, [.command])),
        Entry(id: "system.input-source", shortcut: binding(kVK_Space, [.control])),
        Entry(id: "system.emoji", shortcut: binding(kVK_Space, [.command, .control])),
        Entry(id: "system.mission-control", shortcut: binding(kVK_UpArrow, [.control])),
        Entry(id: "system.app-expose", shortcut: binding(kVK_DownArrow, [.control])),
        Entry(id: "system.space-left", shortcut: binding(kVK_LeftArrow, [.control])),
        Entry(id: "system.space-right", shortcut: binding(kVK_RightArrow, [.control])),
    ]

    /// Returns the stable ID of the known reservation matching `shortcut`.
    public static func id(matching shortcut: Shortcut) -> String? {
        all.first(where: { $0.shortcut == shortcut })?.id
    }
}
