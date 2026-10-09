import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// History preferences pane: retention policy, storage summary, and
/// history open/clear actions. Retention `off` stops new entries;
/// existing entries keep their recorded expiry.
public struct HistoryPaneView: View {
    @Bindable private var model: SettingsViewModel
    @State private var stats = HistoryPaneStats()
    @State private var confirmClear = false

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Picker(OCUIStrings.historyRetention, selection: retentionBinding) {
                    Text(OCUIStrings.historyRetentionDay).tag(HistoryRetention.oneDay)
                    Text(OCUIStrings.historyRetentionWeek).tag(HistoryRetention.oneWeek)
                    Text(OCUIStrings.historyRetentionMonth).tag(HistoryRetention.oneMonth)
                    Text(OCUIStrings.historyRetentionOff).tag(HistoryRetention.off)
                }
                Text(OCUIStrings.historyRetentionHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Text(OCUIStrings.historyStorage)
                    Spacer()
                    Text(storageText)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button(OCUIStrings.historyOpen) {
                        model.workflowActions?.openHistory()
                    }
                    .disabled(model.workflowActions == nil)
                    Button(OCUIStrings.historyClear) {
                        confirmClear = true
                    }
                    .disabled(model.workflowActions == nil || stats.itemCount == 0)
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.history)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.historyTitle)
        .frame(minWidth: 320)
        .task {
            await loadStats()
        }
        .confirmationDialog(
            OCUIStrings.historyClearTitle, isPresented: $confirmClear, titleVisibility: .visible
        ) {
            Button(OCUIStrings.historyClearAction, role: .destructive) {
                Task {
                    await model.workflowActions?.clearHistory()
                    await loadStats()
                }
            }
            Button(OCUIStrings.historyClearCancel, role: .cancel) {}
        } message: {
            Text(OCUIStrings.historyClearMessage)
        }
    }

    private var storageText: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(stats.totalBytes), countStyle: .file)
        return String(
            format: OCUIStrings.historyStorageValue, String(stats.itemCount), size)
    }

    private func loadStats() async {
        if let actions = model.workflowActions {
            stats = await actions.loadHistoryStats()
        }
    }

    private var retentionBinding: Binding<HistoryRetention> {
        Binding(
            get: { model.snapshot.historyRetention },
            set: { value in Task { await model.update { $0.historyRetention = value } } })
    }
}
