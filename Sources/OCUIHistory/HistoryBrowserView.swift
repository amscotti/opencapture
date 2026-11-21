import AppKit
import OCCore
import OCDesign
import OCHistory
import SwiftUI

/// History browser (HIST-01…04): toolbar with type filter and clear,
/// lazy thumbnail grid with date sections, hover actions, multi-select
/// with a context menu, double-click to annotate, and a retention
/// footer. Images double-click into Annotate; projects open in the
/// editor through the same action.
public struct HistoryBrowserView: View {
    @Bindable var model: HistoryBrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedEntryID: UUID?

    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 12)]

    public init(model: HistoryBrowserModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if model.filteredEntries.isEmpty {
                emptyState
            } else {
                grid
            }
            Divider()
            footer
        }
        .searchable(text: $model.searchText, prompt: HistoryStrings.searchPrompt)
        .task {
            await model.refresh()
        }
        .confirmationDialog(
            HistoryStrings.clearConfirmTitle,
            isPresented: $model.confirmClear,
            titleVisibility: .visible
        ) {
            Button(HistoryStrings.clearConfirmAction, role: .destructive) {
                Task {
                    await model.actions.clear()
                    await model.refresh()
                }
            }
            Button(HistoryStrings.cancel, role: .cancel) {}
        } message: {
            Text(HistoryStrings.clearConfirmMessage)
        }
    }

    private var toolbar: some View {
        HStack {
            Text(HistoryStrings.title)
                .font(OCDesignTokens.Font.title)
            Spacer()
            Picker(HistoryStrings.filter, selection: $model.filter) {
                Text(HistoryStrings.filterAll).tag(HistoryFilterKind.all)
                Text(HistoryStrings.filterScreenshots).tag(HistoryFilterKind.screenshots)
                Text(HistoryStrings.filterScrolls).tag(HistoryFilterKind.scrolls)
                Text(HistoryStrings.filterImports).tag(HistoryFilterKind.imports)
                Text(HistoryStrings.filterProjects).tag(HistoryFilterKind.projects)
                Text(HistoryStrings.filterRecordings).tag(HistoryFilterKind.recordings)
                Text(HistoryStrings.filterStudios).tag(HistoryFilterKind.studios)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 220)
            Button(HistoryStrings.clear) {
                model.confirmClear = true
            }
            .disabled(model.entries.isEmpty)
        }
        .padding(OCDesignTokens.Geometry.paddingM)
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
                ForEach(model.sections, id: \.id) { section in
                    Section {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(section.entries, id: \.id) { entry in
                                HistoryCellView(
                                    model: model, entry: entry,
                                    focusedID: $focusedEntryID)
                            }
                        }
                    } header: {
                        Text(section.title)
                            .font(OCDesignTokens.Font.headline)
                    }
                }
            }
            .padding(OCDesignTokens.Geometry.paddingM)
        }
    }

    private var emptyState: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Spacer()
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(model.entries.isEmpty ? HistoryStrings.emptyTitle : HistoryStrings.noMatchesTitle)
                .font(OCDesignTokens.Font.headline)
            Text(model.entries.isEmpty ? HistoryStrings.emptyMessage : HistoryStrings.noMatchesMessage)
                .font(OCDesignTokens.Font.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(OCDesignTokens.Geometry.paddingL)
    }

    private var footer: some View {
        HStack {
            Text(footerText)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(OCDesignTokens.Geometry.paddingS)
    }

    private var footerText: String {
        if model.retention == .off {
            return HistoryStrings.retentionOff
        }
        let count = String(format: HistoryStrings.itemsCount, String(model.storage.itemCount))
        let keeping: String =
            switch model.retention {
            case .oneDay: HistoryStrings.retentionDay
            case .oneWeek: HistoryStrings.retentionWeek
            case .oneMonth: HistoryStrings.retentionMonth
            case .off: ""
            }
        let size = ByteCountFormatter.string(fromByteCount: Int64(model.storage.totalBytes), countStyle: .file)
        return String(format: HistoryStrings.retentionFooter, "\(keeping) · \(count)", size)
    }
}

extension View {
    /// VoiceOver OCR action, present only for image entries.
    @ViewBuilder
    func ocrAccessibilityAction(entry: HistoryEntry, model: HistoryBrowserModel) -> some View {
        if entry.kind != .project, entry.kind != .studio, entry.kind != .recording {
            self.accessibilityAction(named: Text(HistoryStrings.ocr)) {
                model.actions.ocr(entry)
            }
        } else {
            self
        }
    }
}
