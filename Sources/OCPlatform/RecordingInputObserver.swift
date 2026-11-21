import AppKit
import Foundation
import OCCore

/// Display labels for observed key events (REC-08).
///
/// Labels are overlay/chord display strings built from the event's
/// layout-resolved characters plus modifier symbols: `⌘C`, `⌥←`,
/// `⇧F5`. There is intentionally no path from a label back to a
/// typed password in a secure field: macOS suppresses key-event
/// delivery to global monitors while Secure Event Input is enabled,
/// so password keystrokes never reach the observer at all. Bare
/// typing in normal fields is additionally dropped by the service
/// unless the user opts into full-keys display.
public enum KeyLabelFormatter {
    /// Formats a key event as `(label, isShortcut)`. Nil when the
    /// event carries no displayable key. Special keys (arrows,
    /// navigation, tab, return, ⌫) and function keys always count
    /// as shortcuts; printable characters count only with ⌘/⌥/⌃
    /// held, so bare typing stays out of the modifiers-only
    /// journal.
    public static func format(_ event: NSEvent) -> (label: String, isShortcut: Bool)? {
        guard event.type == .keyDown else {
            return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let symbols = modifierSymbols(flags: flags, special: event.specialKey)
        if event.keyCode == Self.escapeKeyCode {
            return (symbols + "⎋", true)
        }
        if let special = event.specialKey, let glyph = specialGlyph(special) {
            return (symbols + glyph, true)
        }
        return characterLabel(event: event, symbols: symbols, flags: flags)
    }

    /// Modifier prefix symbols (`⌃⌥⇧⌘`): ⇧ shows only when chorded
    /// or paired with a special key.
    private static func modifierSymbols(flags: NSEvent.ModifierFlags, special: NSEvent.SpecialKey?) -> String {
        var symbols = ""
        if flags.contains(.control) {
            symbols += "⌃"
        }
        if flags.contains(.option) {
            symbols += "⌥"
        }
        if flags.contains(.shift), isChorded(flags) || special != nil {
            symbols += "⇧"
        }
        if flags.contains(.command) {
            symbols += "⌘"
        }
        return symbols
    }

    private static func isChorded(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.command) || flags.contains(.option) || flags.contains(.control)
    }

    /// Labels the event's character: function keys by key code,
    /// backspace (U+007F) as typing-like, else the printable glyph
    /// uppercased under modifiers.
    private static func characterLabel(
        event: NSEvent, symbols: String, flags: NSEvent.ModifierFlags
    ) -> (label: String, isShortcut: Bool)? {
        let chorded = isChorded(flags)
        let raw = rawCharacters(event: event)
        guard let scalar = raw.unicodeScalars.first else {
            return nil
        }
        // Function-key range (private use): label by key code.
        if (0xF700...0xF8FF).contains(scalar.value) {
            guard let function = functionKeyLabel(keyCode: event.keyCode) else {
                return nil
            }
            return (symbols + function, true)
        }
        // Backspace arrives as DELETE (U+007F): typing-like, so it
        // counts as a shortcut only when chorded.
        if scalar.value == 0x7F {
            return (symbols + "⌫", chorded)
        }
        let trimmed = raw.trimmingCharacters(in: .controlCharacters)
        guard let printable = trimmed.unicodeScalars.first else {
            return nil
        }
        var key = String(printable)
        if !symbols.isEmpty, key.count == 1, key == key.lowercased() {
            key = key.uppercased()
        }
        return (symbols + key, chorded)
    }

    private static func rawCharacters(event: NSEvent) -> String {
        event.charactersIgnoringModifiers ?? event.characters ?? ""
    }

    /// Virtual key code of the Escape key.
    public static let escapeKeyCode: UInt16 = 53

    /// Special keys to their display glyphs. NSEvent reports the ⌫
    /// key (U+007F) as `.delete`; unlisted keys have no glyph. Built
    /// per call: `NSEvent.SpecialKey` is not Sendable, so a shared
    /// static table would be concurrency-unsafe.
    private static func specialGlyphs() -> [NSEvent.SpecialKey: String] {
        [
            .backspace: "⌫",
            .delete: "⌫",
            .deleteForward: "⌦",
            .tab: "⇥",
            .carriageReturn: "⏎",
            .newline: "⏎",
            .enter: "⌤",
            .leftArrow: "←",
            .rightArrow: "→",
            .upArrow: "↑",
            .downArrow: "↓",
            .home: "↖",
            .end: "↘",
            .pageUp: "⇞",
            .pageDown: "⇟",
            .help: "?",
            .insert: "⎀",
        ]
    }

    /// Maps special keys to their display glyphs.
    public static func specialGlyph(_ special: NSEvent.SpecialKey) -> String? {
        specialGlyphs()[special]
    }

    /// Virtual key codes to function-key labels (F1–F12 only).
    private static let functionKeyLabels: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4",
        96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// Display label for a function key by virtual key code
    /// (F1–F12 only; other codes return nil).
    public static func functionKeyLabel(keyCode: UInt16) -> String? {
        functionKeyLabels[keyCode]
    }
}

/// Global input observer for recordings (REC-08, REC-09).
///
/// One set of global event monitors capturing cursor movement,
/// clicks, and key chords. Observation starts when recording
/// starts and stops when it stops — countdown, pause, and idle
/// never observe keys — and requires Input Monitoring permission:
/// without it the monitors deliver nothing, the key overlay stays
/// empty, and recording continues (the setup surface warns).
/// Positions are flipped to top-left-origin desktop points before
/// emission; cursor moves are throttled to 30 Hz so the journal
/// stays bounded while the cursor ring stays smooth.
/// Main-thread-confined holder for global monitor tokens. The
/// tokens are opaque non-Sendable values; every access runs on the
/// main thread, which the observer guarantees.
private final class MonitorBox: @unchecked Sendable {
    var tokens: [Any] = []
}

public actor GlobalInputObserver {
    /// Maximum cursor-move emission rate (events per second).
    public static let cursorHertz: Double = 30

    private let monitors = MonitorBox()
    private var lastMoveHostTime: Double = -.infinity
    private var mainDisplayHeight: Double = 0
    private var running: Bool = false

    public init() {}

    public var isRunning: Bool {
        running
    }

    /// Starts observation, delivering events to `sink`. Safe to
    /// call when already running (a no-op). Must be called with
    /// Input Monitoring permission; without it the monitors
    /// deliver nothing and recording visibly lacks input overlays.
    public func start(sink: @escaping @Sendable (ObservedInputEvent) -> Void) async {
        guard !running else {
            return
        }
        running = true
        let height = await MainActor.run { () -> Double in
            // AppKit desktop origin anchors at the primary display (screens.first),
            // never the active-focus screen (NSScreen.main).
            Double(NSScreen.screens.first?.frame.height ?? 0)
        }
        mainDisplayHeight = height
        let throttle = 1 / Self.cursorHertz
        let box = monitors
        await MainActor.run {
            let mouse = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged],
                handler: { [weak self] _ in
                    let location = NSEvent.mouseLocation
                    guard let self else {
                        return
                    }
                    Task {
                        await self.noteMove(location: location, throttle: throttle, sink: sink)
                    }
                })
            let clicks = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
                handler: { [weak self] event in
                    let location = NSEvent.mouseLocation
                    let type = event.type
                    let buttonNumber = event.buttonNumber
                    let clickCount = event.clickCount
                    guard let self else {
                        return
                    }
                    Task {
                        await self.noteClick(
                            location: location, type: type, buttonNumber: buttonNumber,
                            clickCount: clickCount, sink: sink)
                    }
                })
            let keys = NSEvent.addGlobalMonitorForEvents(
                matching: [.keyDown],
                handler: { event in
                    GlobalInputObserver.noteKey(event: event, sink: sink)
                })
            box.tokens = [mouse, clicks, keys].compactMap { $0 }
        }
    }

    /// Stops observation and removes every monitor.
    public func stop() async {
        guard running else {
            return
        }
        running = false
        let box = monitors
        await MainActor.run {
            for token in box.tokens {
                NSEvent.removeMonitor(token)
            }
            box.tokens = []
        }
    }

    /// Converts an AppKit screen point (origin bottom-left) to
    /// desktop points (origin top-left) for the observer's main
    /// display height.
    public static func flipY(_ point: CGPoint, mainDisplayHeight: Double) -> CGPoint {
        CGPoint(x: point.x, y: mainDisplayHeight - point.y)
    }

    private func noteMove(
        location: NSPoint, throttle: Double, sink: @Sendable (ObservedInputEvent) -> Void
    ) {
        guard running else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastMoveHostTime >= throttle else {
            return
        }
        lastMoveHostTime = now
        let point = Self.flipY(location, mainDisplayHeight: mainDisplayHeight)
        sink(
            ObservedInputEvent(
                hostTime: now, kind: .cursorMove,
                x: Double(point.x), y: Double(point.y)))
    }

    private func noteClick(
        location: NSPoint, type: NSEvent.EventType, buttonNumber: Int,
        clickCount: Int, sink: @Sendable (ObservedInputEvent) -> Void
    ) {
        guard running else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let point = Self.flipY(location, mainDisplayHeight: mainDisplayHeight)
        let button: Int =
            switch type {
            case .rightMouseDown: 1
            case .otherMouseDown: buttonNumber
            default: 0
            }
        sink(
            ObservedInputEvent(
                hostTime: now, kind: .click(button: button, clickCount: clickCount),
                x: Double(point.x), y: Double(point.y)))
    }

    private nonisolated static func noteKey(event: NSEvent, sink: @Sendable (ObservedInputEvent) -> Void) {
        guard let formatted = KeyLabelFormatter.format(event) else {
            return
        }
        sink(
            ObservedInputEvent(
                hostTime: ProcessInfo.processInfo.systemUptime,
                kind: .key(label: formatted.label, isShortcut: formatted.isShortcut)))
    }
}
