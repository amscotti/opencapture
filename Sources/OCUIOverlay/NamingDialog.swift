import AppKit
import OCDesign
import SwiftUI

/// Naming dialog outcome (CAP-13). Discard cancels pending output
/// actions and must not leave an auto-saved file behind.
public enum NamingOutcome: Sendable, Equatable {
    /// Proceed with the edited name.
    case proceed(name: String)
    /// Explicitly cancel pending output actions without saving anything.
    case discard
    /// Close the dialog without deciding: Esc in either style,
    /// window close in rename, or programmatic dismiss. Callers
    /// abandon pending output, like an explicit discard.
    case cancel
}

/// The dialog style: ask-after-capture offers Save/Rename/Discard;
/// overlay rename offers Rename/Cancel.
public enum NamingStyle: Sendable, Equatable {
    case askForName
    case rename
}

public struct NamingDialogView: View {
    let style: NamingStyle
    @State var name: String
    let onDone: (NamingOutcome) -> Void

    public init(style: NamingStyle, initialName: String, onDone: @escaping (NamingOutcome) -> Void) {
        self.style = style
        _name = State(initialValue: initialName)
        self.onDone = onDone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(OCOverlayStrings.namingTitle)
                .font(OCDesignTokens.Font.headline)
            TextField(OCOverlayStrings.namingField, text: $name)
                .textFieldStyle(.roundedBorder)
            Text(OCOverlayStrings.namingCounterNote)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                if style == .askForName {
                    // Esc never fires this button: it exits through
                    // onExitCommand below as .cancel, never .discard.
                    Button(OCOverlayStrings.namingDiscard) {
                        onDone(.discard)
                    }
                } else {
                    Button(OCOverlayStrings.namingCancel) {
                        onDone(.cancel)
                    }
                    .keyboardShortcut(.cancelAction)
                }
                Button(primaryLabel) {
                    onDone(.proceed(name: name))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(width: 360)
        .onExitCommand {
            if style == .askForName {
                onDone(.cancel)
            }
        }
    }

    private var primaryLabel: String {
        style == .askForName ? OCOverlayStrings.namingSave : OCOverlayStrings.namingRename
    }
}

/// Hosts the naming dialog in a small centered panel. The result
/// closure runs exactly once: on a button decision, on dismiss, or
/// on window close (red-X resolves to the style's cancel outcome so
/// the awaiting caller always resumes).
@MainActor
public final class NamingDialogController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var result: ((NamingOutcome) -> Void)?
    private var style: NamingStyle = .rename

    public override init() {
        super.init()
    }

    public func show(style: NamingStyle, initialName: String, result: @escaping (NamingOutcome) -> Void) {
        dismiss()
        self.result = result
        self.style = style
        let view = NamingDialogView(style: style, initialName: initialName) { [weak self] outcome in
            self?.finish(with: outcome)
        }
        let hosting = NSHostingView(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        panel.contentView = hosting
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        panel.level = .modalPanel
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Red-X (or any window close) resolves the pending result with
    /// the style's close outcome: discard in the ask-after-capture
    /// dialog, cancel in rename. Either way the capture session
    /// returns to idle instead of wedging.
    public func windowWillClose(_ notification: Notification) {
        finish(with: style == .askForName ? .discard : .cancel)
    }

    public func dismiss() {
        if result != nil {
            finish(with: .cancel)
        } else {
            panel?.orderOut(nil)
            panel = nil
        }
    }

    private func finish(with outcome: NamingOutcome) {
        guard let result else {
            return
        }
        self.result = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        result(outcome)
    }
}
