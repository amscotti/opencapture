import AppKit
import Carbon
import Foundation

/// Carbon modifier bits for a global hotkey.
///
/// Only command, shift, option, and control participate. Caps lock, function,
/// and device-specific flags are ignored when converting from `NSEvent`.
public struct HotkeyModifiers: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = HotkeyModifiers(rawValue: UInt32(cmdKey))
    public static let shift = HotkeyModifiers(rawValue: UInt32(shiftKey))
    public static let option = HotkeyModifiers(rawValue: UInt32(optionKey))
    public static let control = HotkeyModifiers(rawValue: UInt32(controlKey))

    /// Converts AppKit modifier flags, dropping everything except the four
    /// hotkey modifiers.
    public init(appKitFlags flags: NSEvent.ModifierFlags) {
        var result = HotkeyModifiers([])
        if flags.contains(.command) {
            result.insert(.command)
        }
        if flags.contains(.shift) {
            result.insert(.shift)
        }
        if flags.contains(.option) {
            result.insert(.option)
        }
        if flags.contains(.control) {
            result.insert(.control)
        }
        self = result
    }

    /// Glyphs in canonical order: control, option, shift, command.
    public var displayString: String {
        var text = ""
        if contains(.control) {
            text += "⌃"
        }
        if contains(.option) {
            text += "⌥"
        }
        if contains(.shift) {
            text += "⇧"
        }
        if contains(.command) {
            text += "⌘"
        }
        return text
    }
}

/// A global keyboard shortcut: a Carbon virtual key code plus modifiers.
public struct Shortcut: Sendable, Hashable, Equatable, Codable {
    /// Carbon virtual key code (for example `kVK_ANSI_A`).
    public let keyCode: UInt32
    public let modifiers: HotkeyModifiers

    public init(keyCode: UInt32, modifiers: HotkeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Builds a shortcut from a key-down event. Returns nil when the event
    /// carries no usable key code or no hotkey modifiers.
    public init?(keyEvent event: NSEvent) {
        guard event.type == .keyDown else {
            return nil
        }
        let modifiers = HotkeyModifiers(appKitFlags: event.modifierFlags)
        guard !modifiers.isEmpty else {
            return nil
        }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }

    /// Human-readable form such as `⌃⌥Space` or `⇧⌘F5`.
    public var displayString: String {
        modifiers.displayString + (ShortcutGlyphs.name(for: keyCode) ?? "Key \(keyCode)")
    }

    /// True for the bare Delete / Forward-Delete keys, which clear a
    /// binding in the recorder instead of capturing.
    public static func isClearKey(keyCode: UInt32) -> Bool {
        Int(keyCode) == kVK_Delete || Int(keyCode) == kVK_ForwardDelete
    }
}

/// Key-code display names. Fixed names cover function and special keys;
/// printable keys resolve through the active keyboard layout so non-US
/// layouts show the correct glyph.
public enum ShortcutGlyphs {
    /// Fixed names that never depend on layout.
    public static func fixedName(for keyCode: UInt32) -> String? {
        fixedNames[Int(keyCode)]
    }

    private static let fixedNames: [Int: String] = [
        kVK_F1: "F1",
        kVK_F2: "F2",
        kVK_F3: "F3",
        kVK_F4: "F4",
        kVK_F5: "F5",
        kVK_F6: "F6",
        kVK_F7: "F7",
        kVK_F8: "F8",
        kVK_F9: "F9",
        kVK_F10: "F10",
        kVK_F11: "F11",
        kVK_F12: "F12",
        kVK_F13: "F13",
        kVK_F14: "F14",
        kVK_F15: "F15",
        kVK_F16: "F16",
        kVK_F17: "F17",
        kVK_F18: "F18",
        kVK_F19: "F19",
        kVK_Space: "Space",
        kVK_Return: "↩",
        kVK_Tab: "⇥",
        kVK_Escape: "⎋",
        kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←",
        kVK_RightArrow: "→",
        kVK_UpArrow: "↑",
        kVK_DownArrow: "↓",
        kVK_Home: "↖",
        kVK_End: "↘",
        kVK_PageUp: "⇞",
        kVK_PageDown: "⇟",
    ]

    /// Display name for any key code: fixed names first, then the active
    /// layout via `UCKeyTranslate`, else nil.
    public static func name(for keyCode: UInt32) -> String? {
        if let fixed = fixedName(for: keyCode) {
            return fixed
        }
        return layoutGlyph(for: keyCode)
    }

    /// Serializes Text Input Services access. TIS keyboard APIs are not
    /// thread-safe: concurrent `TISCopyCurrentKeyboardInputSource` calls
    /// abort inside HIToolbox (measured under parallel tests), so every
    /// layout lookup runs on this queue.
    private static let layoutQueue = DispatchQueue(label: "com.opencapture.hotkeys.layout")

    /// Resolves a printable glyph through the current input source.
    /// Returns nil when the layout has no mapping for the key code.
    public static func layoutGlyph(for keyCode: UInt32) -> String? {
        guard keyCode <= UInt32(UInt16.max) else {
            return nil
        }
        return layoutQueue.sync {
            layoutGlyphLocked(for: keyCode)
        }
    }

    private static func layoutGlyphLocked(for keyCode: UInt32) -> String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = unsafeBitCast(property, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(data) else {
            return nil
        }
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            var deadKeyState: UInt32 = 0
            let status = UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState, 4, &length, &chars)
            guard status == noErr, length > 0 else {
                return nil
            }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }
}
