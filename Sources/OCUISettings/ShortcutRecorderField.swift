import AppKit
import OCCore
import OCDesign
import OCHotkeys
import SwiftUI

/// Shortcut capture field. Click to arm, press the key combination, Escape
/// to cancel, Delete to clear. The captured shortcut always carries
/// modifiers; modifier-only presses are ignored.
public struct ShortcutRecorderField: NSViewRepresentable {
    public var binding: Shortcut?
    public var label: String
    public var placeholder: String
    public var recordingPrompt: String
    public var onCapture: (Shortcut?) -> Void

    public init(
        binding: Shortcut?, label: String, placeholder: String, recordingPrompt: String,
        onCapture: @escaping (Shortcut?) -> Void
    ) {
        self.binding = binding
        self.label = label
        self.placeholder = placeholder
        self.recordingPrompt = recordingPrompt
        self.onCapture = onCapture
    }

    public func makeNSView(context: Context) -> RecorderView {
        RecorderView()
    }

    public func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.configure(
            display: binding?.displayString,
            label: label,
            placeholder: placeholder,
            recordingPrompt: recordingPrompt,
            onCapture: onCapture)
    }
}

/// AppKit recorder behind `ShortcutRecorderField`. Main-thread only, like
/// every `NSView`; the capture closure runs on the main thread.
public final class RecorderView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var display: String?
    private var fieldLabel = ""
    private var placeholderText = ""
    private var recordingPromptText = ""
    private var onCapture: ((Shortcut?) -> Void)?
    private var recording = false
    private var lastAnnouncedValue: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = OCDesignTokens.Geometry.radiusS
        label.isEditable = false
        label.isSelectable = false
        label.alignment = .center
        label.font = .systemFont(ofSize: 12, weight: .medium)
        // The view exposes its own label; the inner text must not echo it.
        label.setAccessibilityElement(false)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        let inset = OCDesignTokens.Geometry.paddingS
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("unavailable")
    }

    public func configure(
        display: String?, label: String, placeholder: String, recordingPrompt: String,
        onCapture: @escaping (Shortcut?) -> Void
    ) {
        self.display = display
        self.fieldLabel = label
        self.placeholderText = placeholder
        self.recordingPromptText = recordingPrompt
        self.onCapture = onCapture
        updateChrome()
    }

    override public var acceptsFirstResponder: Bool {
        true
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 200, height: OCDesignTokens.Geometry.hitTarget)
    }

    // MARK: - Accessibility

    override public func isAccessibilityElement() -> Bool {
        true
    }

    override public func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override public func accessibilityLabel() -> String? {
        "\(fieldLabel): \(accessibilityState)"
    }

    override public func accessibilityValue() -> Any? {
        accessibilityState
    }

    override public func isAccessibilityFocused() -> Bool {
        window?.firstResponder == self
    }

    override public func setAccessibilityFocused(_ focused: Bool) {
        if focused {
            window?.makeFirstResponder(self)
        } else if isAccessibilityFocused() {
            window?.makeFirstResponder(nil)
        }
    }

    private var accessibilityState: String {
        if recording {
            return recordingPromptText
        }
        return display ?? placeholderText
    }

    override public func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            recording = true
            updateChrome()
        }
        return accepted
    }

    override public func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            recording = false
            updateChrome()
        }
        return resigned
    }

    override public func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override public func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        // Bare Delete clears the binding; anything with modifiers captures.
        if event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) {
            if Shortcut.isClearKey(keyCode: UInt32(event.keyCode)) {
                stopRecording()
                onCapture?(nil)
                return
            }
            super.keyDown(with: event)
            return
        }
        guard let shortcut = Shortcut(keyEvent: event) else {
            super.keyDown(with: event)
            return
        }
        stopRecording()
        onCapture?(shortcut)
    }

    override public func cancelOperation(_ sender: Any?) {
        stopRecording()
    }

    private func stopRecording() {
        recording = false
        window?.makeFirstResponder(nil)
        updateChrome()
    }

    private func updateChrome() {
        if recording {
            label.stringValue = recordingPromptText
            label.textColor = .secondaryLabelColor
        } else if let display {
            label.stringValue = display
            label.textColor = .labelColor
        } else {
            label.stringValue = placeholderText
            label.textColor = .tertiaryLabelColor
        }
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = 1
        if recording {
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        toolTip = recording ? recordingPromptText : display
        needsDisplay = true
        announceValueChange()
    }

    /// Announces state changes (armed, captured, cleared) exactly once
    /// per distinct value, and only once hosted in a window.
    private func announceValueChange() {
        let value = accessibilityState
        guard value != lastAnnouncedValue, window != nil else {
            lastAnnouncedValue = value
            return
        }
        lastAnnouncedValue = value
        NSAccessibility.post(element: self, notification: .valueChanged, userInfo: nil)
    }
}
