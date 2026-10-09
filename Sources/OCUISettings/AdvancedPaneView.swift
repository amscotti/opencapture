import OCDesign
import OCSettings
import SwiftUI

/// Advanced preferences pane: local URL-command honoring and the
/// explicit clear-everything command for app-managed captured data.
/// Destructive actions confirm first and report what they removed.
public struct AdvancedPaneView: View {
    @Bindable private var model: SettingsViewModel
    @State private var confirmClear = false

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Toggle(OCUIStrings.advancedURLs, isOn: urlsBinding)
                Text(OCUIStrings.advancedURLsHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Text(OCUIStrings.advancedClearHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                Button(OCUIStrings.advancedClear) {
                    confirmClear = true
                }
                .disabled(model.workflowActions == nil)
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.advanced)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.advancedTitle)
        .frame(minWidth: 320)
        .confirmationDialog(
            OCUIStrings.advancedClearTitle, isPresented: $confirmClear, titleVisibility: .visible
        ) {
            Button(OCUIStrings.advancedClearAction, role: .destructive) {
                Task {
                    let report = await model.workflowActions?.clearManagedData()
                    if let report {
                        model.toastCenter.show(clearedMessage(report))
                    }
                }
            }
            Button(OCUIStrings.advancedClearCancel, role: .cancel) {}
        } message: {
            Text(OCUIStrings.advancedClearMessage)
        }
    }

    private func clearedMessage(_ report: ClearManagedDataReport) -> String {
        String(
            format: OCUIStrings.advancedCleared,
            String(report.historyRemoved), String(report.pinsRemoved),
            String(report.tempRemoved), String(report.logsRemoved))
    }

    private var urlsBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.urlsEnabled },
            set: { value in Task { await model.update { $0.urlsEnabled = value } } })
    }
}
