import AppKit
import OCCore
import OCDesign
import OCHistory
import SwiftUI

/// One history cell: thumbnail with kind badge, name (inline rename),
/// info line, hover actions, and the multi-select context menu.
/// Keyboard: the cell is focusable (Tab), arrows move across the
/// filtered order, Return annotates/opens, Delete deletes. Action
/// buttons appear on hover for the pointer and on focus for Full
/// Keyboard Access; VoiceOver also gets one accessibility action
/// per entry command.
struct HistoryCellView: View {
    @Bindable var model: HistoryBrowserModel
    let entry: HistoryEntry
    var focusedID: FocusState<UUID?>.Binding
    @FocusState private var renameFieldFocused: Bool
    @State private var hovering = false

    private var isFocused: Bool {
        focusedID.wrappedValue == entry.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            thumbnail
            nameRow
            Text(infoText)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(OCDesignTokens.Geometry.paddingS)
        .background(cellBackground)
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
        .overlay(selectionRing)
        .onTapGesture(count: 2) {
            model.primaryAction(for: entry)
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                model.select(
                    id: entry.id,
                    commandHeld: NSEvent.modifierFlags.contains(.command),
                    shiftHeld: NSEvent.modifierFlags.contains(.shift))
            }
        )
        .onHover { hovering = $0 }
        .focusable()
        .focused(focusedID, equals: entry.id)
        .onKeyPress { press in handleKey(press) }
        .onChange(of: focusedID.wrappedValue) { _, newValue in
            if newValue == entry.id, !model.selection.contains(entry.id) {
                model.select(id: entry.id, commandHeld: false, shiftHeld: false)
            }
        }
        .contextMenu {
            HistoryEntryMenu(model: model, entry: entry)
        }
        .task {
            await model.loadThumbnail(id: entry.id)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.displayName), \(infoText)")
        .accessibilityAddTraits(model.selection.contains(entry.id) ? .isSelected : [])
        .accessibilityAction(named: Text(primaryActionLabel)) {
            model.primaryAction(for: entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.copy)) {
            model.actions.copy(entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.pin)) {
            model.actions.pin(entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.reveal)) {
            model.actions.reveal(entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.restore)) {
            model.actions.restore(entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.rename)) {
            model.beginRename(entry)
        }
        .accessibilityAction(named: Text(HistoryStrings.delete)) {
            let target = entry
            Task {
                await model.actions.deleteEntries([target])
                await model.refresh()
            }
        }
        .ocrAccessibilityAction(entry: entry, model: model)
    }

    private var thumbnail: some View {
        Group {
            if let image = model.thumbnails[entry.id] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                    .fill(OCDesignTokens.Color.canvasDark)
                    .overlay {
                        Image(systemName: kindSymbol)
                            .foregroundStyle(.white.opacity(0.7))
                    }
            }
        }
        .frame(height: 110)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
        .overlay(alignment: .bottomTrailing) { kindBadge }
        .overlay(alignment: .bottom) { cellActions }
    }

    private var nameRow: some View {
        Group {
            if model.renamingID == entry.id {
                TextField("", text: $model.renameText)
                    .focused($renameFieldFocused)
                    .onSubmit { model.commitRename() }
                    .onExitCommand { model.cancelRename() }
                    .textFieldStyle(.roundedBorder)
                    .font(OCDesignTokens.Font.callout)
                    .onAppear { renameFieldFocused = true }
            } else {
                Text(entry.displayName)
                    .font(OCDesignTokens.Font.callout)
                    .lineLimit(1)
            }
        }
    }

    private var primaryActionLabel: String {
        switch entry.kind {
        case .recording:
            return HistoryStrings.play
        case .project, .studio:
            return HistoryStrings.open
        case .screenshot, .scroll, .importImage:
            return HistoryStrings.annotate
        }
    }

    private var infoText: String {
        switch entry.kind {
        case .project: HistoryStrings.filterProjects
        case .studio: HistoryStrings.filterStudios
        case .recording:
            if let duration = entry.durationSeconds {
                "\(entry.pixelWidth)×\(entry.pixelHeight) · \(HistoryFormat.duration(duration))"
            } else {
                "\(entry.pixelWidth)×\(entry.pixelHeight)"
            }
        case .screenshot, .scroll, .importImage:
            "\(entry.pixelWidth)×\(entry.pixelHeight)"
        }
    }

    private var kindSymbol: String {
        switch entry.kind {
        case .screenshot: return "camera.viewfinder"
        case .scroll: return "arrow.up.and.down"
        case .importImage: return "square.and.arrow.down"
        case .project: return "doc"
        case .recording: return "video"
        case .studio: return "film"
        }
    }

    private var kindBadge: some View {
        Image(systemName: kindSymbol)
            .font(OCDesignTokens.Font.caption)
            .foregroundStyle(.white)
            .padding(OCDesignTokens.Geometry.paddingXS)
            .background(OCDesignTokens.Color.readoutChip, in: Circle())
            .padding(OCDesignTokens.Geometry.paddingXS)
    }

    /// Pointer row (hover) plus the keyboard row (focus). The hover
    /// row appears for both pointer and focus so Full Keyboard Access
    /// can Tab from the cell into its buttons; the extra row carries
    /// the context-menu-only commands (restore/OCR/rename) so every
    /// entry action has a Tab path when the cell is focused.
    private var cellActions: some View {
        VStack(spacing: 2) {
            hoverActions
            focusedExtraActions
        }
        .padding(.bottom, OCDesignTokens.Geometry.paddingXS)
    }

    private var hoverActions: some View {
        Group {
            if hovering || isFocused {
                HStack(spacing: 2) {
                    if entry.kind == .recording {
                        hoverButton(symbol: "play.fill", label: HistoryStrings.play) {
                            model.actions.openMovie(entry)
                        }
                    } else {
                        hoverButton(
                            symbol: "pencil.tip.crop.circle",
                            label: (entry.kind == .project || entry.kind == .studio)
                                ? HistoryStrings.open : HistoryStrings.annotate
                        ) {
                            model.actions.annotate(entry)
                        }
                    }
                    hoverButton(symbol: "doc.on.doc", label: HistoryStrings.copy) {
                        model.actions.copy(entry)
                    }
                    if entry.kind != .recording {
                        hoverButton(symbol: "pin", label: HistoryStrings.pin) {
                            model.actions.pin(entry)
                        }
                    }
                    hoverButton(symbol: "folder", label: HistoryStrings.reveal) {
                        model.actions.reveal(entry)
                    }
                    hoverButton(symbol: "trash", label: HistoryStrings.delete) {
                        Task {
                            await model.actions.deleteEntries([entry])
                            await model.refresh()
                        }
                    }
                }
                .padding(OCDesignTokens.Geometry.paddingXS)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
            }
        }
    }

    private var focusedExtraActions: some View {
        Group {
            if isFocused {
                HStack(spacing: 2) {
                    hoverButton(symbol: "arrow.uturn.backward", label: HistoryStrings.restore) {
                        model.actions.restore(entry)
                    }
                    if entry.kind != .project, entry.kind != .studio, entry.kind != .recording {
                        hoverButton(symbol: "text.viewfinder", label: HistoryStrings.ocr) {
                            model.actions.ocr(entry)
                        }
                    }
                    hoverButton(symbol: "square.and.pencil", label: HistoryStrings.rename) {
                        model.beginRename(entry)
                    }
                }
                .padding(OCDesignTokens.Geometry.paddingXS)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
            }
        }
    }

}

/// Keyboard handling and shared chrome for the history cell.
extension HistoryCellView {
    private var targetedEntries: [HistoryEntry] {
        if model.selection.contains(entry.id) {
            return model.selectedEntries
        }
        return [entry]
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard model.renamingID == nil else {
            return .ignored
        }
        switch press.key {
        case .return:
            model.primaryAction(for: entry)
            return .handled
        case .delete, .deleteForward:
            let targets = targetedEntries
            Task {
                await model.actions.deleteEntries(targets)
                await model.refresh()
            }
            return .handled
        case .leftArrow, .upArrow:
            moveFocus(by: -1, extend: press.modifiers.contains(.shift))
            return .handled
        case .rightArrow, .downArrow:
            moveFocus(by: 1, extend: press.modifiers.contains(.shift))
            return .handled
        default:
            return .ignored
        }
    }

    private func moveFocus(by delta: Int, extend: Bool) {
        guard let neighbor = model.neighborID(of: entry.id, offsetBy: delta) else {
            return
        }
        focusedID.wrappedValue = neighbor
        model.select(id: neighbor, commandHeld: false, shiftHeld: extend)
    }

    private func hoverButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
        .help(label)
        .accessibilityLabel(label)
    }

    private var cellBackground: some View {
        RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
            .fill(.regularMaterial)
    }

    private var selectionRing: some View {
        RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
            .stroke(
                model.selection.contains(entry.id) ? OCDesignTokens.Color.accentPrimary : Color.clear,
                lineWidth: 2)
    }
}

/// Context menu for one entry, applied to the whole selection for
/// bulk-capable actions (HIST-03/04).
struct HistoryEntryMenu: View {
    @Bindable var model: HistoryBrowserModel
    let entry: HistoryEntry

    var body: some View {
        if entry.kind == .recording {
            Button(HistoryStrings.play) {
                model.actions.openMovie(entry)
            }
        } else {
            Button((entry.kind == .project || entry.kind == .studio) ? HistoryStrings.open : HistoryStrings.annotate) {
                model.actions.annotate(entry)
            }
        }
        Button(HistoryStrings.restore) {
            for selected in targetedEntries {
                model.actions.restore(selected)
            }
        }
        Button(HistoryStrings.copy) {
            for selected in targetedEntries {
                model.actions.copy(selected)
            }
        }
        if entry.kind != .recording {
            Button(HistoryStrings.pin) {
                for selected in targetedEntries {
                    model.actions.pin(selected)
                }
            }
        }
        if entry.kind != .project, entry.kind != .studio, entry.kind != .recording {
            Button(HistoryStrings.ocr) {
                model.actions.ocr(entry)
            }
        }
        Button(HistoryStrings.reveal) {
            model.actions.reveal(entry)
        }
        Divider()
        Button(HistoryStrings.rename) {
            model.beginRename(entry)
        }
        Button(HistoryStrings.delete) {
            Task {
                await model.actions.deleteEntries(targetedEntries)
                await model.refresh()
            }
        }
    }

    /// The selection when the right-clicked entry is selected,
    /// otherwise just that entry.
    private var targetedEntries: [HistoryEntry] {
        model.selection.contains(entry.id) ? model.selectedEntries : [entry]
    }
}
