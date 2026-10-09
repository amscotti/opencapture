import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// Shortcuts preferences pane: one recorder row per globally rebindable
/// command, with inline diagnostics and per-pane reset.
public struct ShortcutsPaneView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Text(OCUIStrings.shortcutsHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                ForEach(model.eligibleHotkeys, id: \.rawValue) { action in
                    shortcutRow(for: action)
                }
                Text(OCUIStrings.shortcutsFutureNote)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.shortcuts)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.shortcutsTitle)
        .frame(minWidth: 320)
    }

    private func shortcutRow(for action: ActionID) -> some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            HStack {
                Text(ShortcutTitles.title(for: action))
                    .font(OCDesignTokens.Font.headline)
                Spacer()
                ShortcutRecorderField(
                    binding: model.bindings[action],
                    label: ShortcutTitles.title(for: action),
                    placeholder: OCUIStrings.recorderPlaceholder,
                    recordingPrompt: OCUIStrings.recorderRecording
                ) { captured in
                    Task {
                        await model.rebind(action: action, to: captured)
                    }
                }
                .frame(width: 200, height: OCDesignTokens.Geometry.hitTarget)
                if model.bindings[action] != nil {
                    Button(OCUIStrings.recorderClear) {
                        Task {
                            await model.rebind(action: action, to: nil)
                        }
                    }
                    .buttonStyle(.link)
                }
            }
            if let notice = model.notices[action] {
                Label(notice.text, systemImage: noticeSymbol(notice.level))
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(noticeColor(notice.level))
                    .accessibilityLabel(notice.text)
                if notice.showsSystemSettingsLink {
                    Button(OCUIStrings.remapInSystemSettings) {
                        model.openSystemSettings(.keyboardShortcuts)
                    }
                    .buttonStyle(.link)
                    .font(OCDesignTokens.Font.caption)
                }
            }
        }
    }

    private func noticeSymbol(_ level: ShortcutNoticeLevel) -> String {
        switch level {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func noticeColor(_ level: ShortcutNoticeLevel) -> Color {
        switch level {
        case .success: return OCDesignTokens.Color.successGreen
        case .info: return .secondary
        case .warning: return OCDesignTokens.Color.warningOrange
        case .error: return OCDesignTokens.Color.errorRed
        }
    }
}
