import AppKit
import OCCore
import OCDesign
import OCPlatform
import OCSettings
import SwiftUI

/// One Quick Access card: thumbnail (drag source), info line, action
/// buttons, and a context menu. Only implemented actions appear.
public struct QAOCardView: View {
    let item: QAOItem
    let isNewest: Bool
    let isFocused: Bool
    let onAction: (QAOAction) -> Void
    let onHover: (Bool) -> Void
    let prepareDrag: () -> FileDragTransfer?
    let cardWidth: Double

    public init(
        item: QAOItem, isNewest: Bool, isFocused: Bool,
        onAction: @escaping (QAOAction) -> Void,
        onHover: @escaping (Bool) -> Void,
        prepareDrag: @escaping () -> FileDragTransfer?, cardWidth: Double = QAOCardSize.regular.panelWidth
    ) {
        self.item = item
        self.isNewest = isNewest
        self.isFocused = isFocused
        self.onAction = onAction
        self.onHover = onHover
        self.prepareDrag = prepareDrag
        self.cardWidth = cardWidth
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            thumbnail
            VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
                infoLine
                buttonRow
            }
            Spacer(minLength: 0)
        }
        .padding(OCDesignTokens.Geometry.paddingS)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusL))
        .ocShadowQACard()
        .overlay(focusRing)
        .contextMenu { QAOContextMenu(item: item, onAction: onAction) }
        .background(SwipeDismissView { onAction(.close) })
        .onHover(perform: onHover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.filename), \(infoText)")
    }

    private var thumbnail: some View {
        Image(nsImage: item.thumbnail)
            .resizable()
            .scaledToFit()
            .frame(width: thumbnailWidth, height: OCDesignTokens.QAO.thumbnailHeight)
            .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
            .overlay(
                RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                    .stroke(Color.primary.opacity(0.15), lineWidth: 1)
            )
            .overlay(alignment: .bottomTrailing) { typeBadge }
            .overlay {
                QAOThumbnailDragSource(item: item, prepareDrag: prepareDrag) {
                    onAction(item.isMovie ? .playMovie : .preview)
                }
            }
            .help(
                String(
                    format: OCOverlayStrings.tipWithShortcut, OCOverlayStrings.preview, OCOverlayStrings.shortcutSpace)
            )
            .accessibilityLabel(OCOverlayStrings.preview)
    }

    /// Compact cards reserve full-size action hit targets. The thumbnail
    /// gives up width first, so adding Trash cannot enlarge the panel.
    private var thumbnailWidth: Double {
        Self.thumbnailWidth(cardWidth: cardWidth, isMovie: item.isMovie, autoSaved: item.autoSaved)
    }

    static func thumbnailWidth(cardWidth: Double, isMovie: Bool, autoSaved: Bool) -> Double {
        let count = isMovie ? (autoSaved ? 7.0 : 6.0) : (autoSaved ? 6.0 : 5.0)
        let buttons = count * OCDesignTokens.Geometry.hitTarget + (count - 1) * OCDesignTokens.Geometry.paddingXS
        let padding = OCDesignTokens.Geometry.paddingS * 5
        return min(OCDesignTokens.QAO.thumbnailWidth, max(cardWidth - buttons - padding, 1))
    }

    /// Capture-kind badge over the thumbnail corner.
    private var typeBadge: some View {
        Image(systemName: typeBadgeSymbol)
            .font(OCDesignTokens.Font.caption)
            .foregroundStyle(.white)
            .padding(OCDesignTokens.Geometry.paddingXS)
            .background(OCDesignTokens.Color.readoutChip, in: Circle())
            .accessibilityLabel(typeBadgeLabel)
    }

    private var typeBadgeSymbol: String {
        switch item.kind {
        case .area: return "rectangle.dashed"
        case .window: return "macwindow"
        case .display: return "display"
        case .scroll: return "arrow.up.and.down"
        case .record: return "record.circle"
        }
    }

    private var typeBadgeLabel: String {
        switch item.kind {
        case .area: return OCOverlayStrings.toolbarArea
        case .window: return OCOverlayStrings.toolbarWindow
        case .display: return OCOverlayStrings.toolbarDisplay
        case .scroll: return OCOverlayStrings.toolbarScroll
        case .record: return OCOverlayStrings.toolbarRecord
        }
    }

    private var infoLine: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
            Text(item.filename)
                .font(OCDesignTokens.Font.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                Text(infoText)
                    .font(OCDesignTokens.Font.readout)
                    .lineLimit(1)
                if isNewest {
                    Text(OCOverlayStrings.newest)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(OCDesignTokens.Color.accentPrimary)
                }
            }
        }
    }

    private var infoText: String {
        let dimensions = String(
            format: OCOverlayStrings.dimensions,
            String(Int(item.pixelSize.width)), String(Int(item.pixelSize.height)))
        if let movie = item.movie {
            let size = QAOModelFormat.size(item.byteCount)
            // REC-15: sound sources are part of the card's information.
            if let summary = movie.audioSummary, !summary.isEmpty {
                return "\(dimensions) · \(QAOModelFormat.duration(movie.durationSeconds)) · \(summary) · \(size)"
            }
            return "\(dimensions) · \(QAOModelFormat.duration(movie.durationSeconds)) · \(size)"
        }
        return "\(dimensions) · \(QAOModelFormat.size(item.byteCount))"
    }

    private var buttonRow: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            if item.isMovie {
                cardButton(.playMovie, symbol: "play.fill", label: OCOverlayStrings.play, shortcut: "Space")
                cardButton(
                    .copyFile, symbol: "doc.on.doc", label: OCOverlayStrings.copy, shortcut: "⌘C")
                cardButton(.save, symbol: "square.and.arrow.down", label: OCOverlayStrings.save, shortcut: "⌘S")
                cardButton(.trim, symbol: "scissors", label: OCOverlayStrings.trim)
                cardButton(
                    .openInStudio, symbol: "film.stack", label: OCOverlayStrings.openInStudio, shortcut: "⌘E")
                if item.autoSaved {
                    cardButton(.trash, symbol: "trash", label: OCOverlayStrings.trash)
                }
            } else {
                cardButton(.copyImage, symbol: "doc.on.doc", label: OCOverlayStrings.copy, shortcut: "⌘C")
                cardButton(.save, symbol: "square.and.arrow.down", label: OCOverlayStrings.save, shortcut: "⌘S")
                cardButton(
                    .annotate, symbol: "pencil.tip.crop.circle", label: OCOverlayStrings.annotate, shortcut: "⌘E")
                cardButton(.pin, symbol: "pin", label: OCOverlayStrings.pin, shortcut: "⌘P")
                if item.autoSaved {
                    cardButton(.trash, symbol: "trash", label: OCOverlayStrings.trash)
                }
            }
            Spacer(minLength: 0)
            cardButton(.close, symbol: "xmark", label: OCOverlayStrings.close, shortcut: "⌘W")
        }
    }

    /// Card action button. Tooltips pair the name with the focused-card
    /// shortcut the panel handles; actions without a shortcut (Trash)
    /// stay name-only.
    private func cardButton(_ action: QAOAction, symbol: String, label: String, shortcut: String? = nil) -> some View {
        Button {
            onAction(action)
        } label: {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
        .help(tooltip(label: label, shortcut: shortcut))
        .accessibilityLabel(label)
    }

    private func tooltip(label: String, shortcut: String?) -> String {
        guard let shortcut else {
            return label
        }
        return String(format: OCOverlayStrings.tipWithShortcut, label, shortcut)
    }

    private var cardBackground: some View {
        OCMaterialBackground(material: .popover, cornerRadius: OCDesignTokens.Geometry.radiusL)
    }

    private var focusRing: some View {
        RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusL)
            .stroke(isFocused ? OCDesignTokens.Color.accentPrimary : Color.clear, lineWidth: 2)
    }
}

/// Card context menu: the implemented QAO-05 set, including
/// transforms, pin, share, and print.
public struct QAOContextMenu: View {
    let item: QAOItem
    let onAction: (QAOAction) -> Void

    public init(item: QAOItem, onAction: @escaping (QAOAction) -> Void) {
        self.item = item
        self.onAction = onAction
    }

    public var body: some View {
        if item.isMovie {
            Button(OCOverlayStrings.play) { onAction(.playMovie) }
            Button(OCOverlayStrings.copyFile) { onAction(.copyFile) }
            Divider()
            Button(OCOverlayStrings.saveAs) { onAction(.saveAs) }
            Button(OCOverlayStrings.saveAll) { onAction(.saveAll) }
            Button(OCOverlayStrings.trim) { onAction(.trim) }
            Button(OCOverlayStrings.openInStudio) { onAction(.openInStudio) }
            Divider()
            Button(OCOverlayStrings.rename) { onAction(.rename) }
            if item.savedURL != nil {
                Button(OCOverlayStrings.reveal) { onAction(.reveal) }
            }
            if item.autoSaved {
                Button(OCOverlayStrings.trash) { onAction(.trash) }
            }
            Divider()
            Button(OCOverlayStrings.closeAll) { onAction(.closeAll) }
        } else {
            Button(OCOverlayStrings.copy) { onAction(.copyImage) }
            Button(OCOverlayStrings.copyFile) { onAction(.copyFile) }
            Divider()
            Button(OCOverlayStrings.saveAs) { onAction(.saveAs) }
            Button(OCOverlayStrings.saveAll) { onAction(.saveAll) }
            Divider()
            Button(OCOverlayStrings.rename) { onAction(.rename) }
            if item.scale.pixelsPerPoint > 1 {
                Button(OCOverlayStrings.scale1x) { onAction(.scale1x) }
            }
            if item.savedURL != nil {
                Button(OCOverlayStrings.reveal) { onAction(.reveal) }
            }
            if item.autoSaved {
                Button(OCOverlayStrings.trash) { onAction(.trash) }
            }
            Divider()
            Button(OCOverlayStrings.annotate) { onAction(.annotate) }
            Button(OCOverlayStrings.pin) { onAction(.pin) }
            Button(OCOverlayStrings.pinOCR) { onAction(.ocr) }
            Button(OCOverlayStrings.rotateLeft) { onAction(.rotateLeft) }
            Button(OCOverlayStrings.rotateRight) { onAction(.rotateRight) }
            Button(OCOverlayStrings.flipHorizontal) { onAction(.flipHorizontal) }
            Button(OCOverlayStrings.flipVertical) { onAction(.flipVertical) }
            Divider()
            Button(OCOverlayStrings.share) { onAction(.share) }
            Button(OCOverlayStrings.print) { onAction(.print) }
            Divider()
            Button(OCOverlayStrings.closeAll) { onAction(.closeAll) }
        }
    }
}

/// The card stack: newest on top, up to N visible, with a
/// keyboard-reachable overflow affordance instead of silent
/// disappearance.
public struct QAOStackView: View {
    @Bindable var model: QAOModel
    let onAction: (QAOAction, QAOItem?) -> Void
    let dragURL: (QAOItem) -> URL?
    let cardWidth: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        model: QAOModel,
        onAction: @escaping (QAOAction, QAOItem?) -> Void,
        dragURL: @escaping (QAOItem) -> URL?, cardWidth: Double = QAOCardSize.regular.panelWidth
    ) {
        self.model = model
        self.onAction = onAction
        self.dragURL = dragURL
        self.cardWidth = cardWidth
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingS) {
            ForEach(model.visibleItems) { item in
                QAOCardView(
                    item: item,
                    isNewest: item.id == model.items.first?.id,
                    isFocused: item.id == model.focusedItemID,
                    onAction: { onAction($0, item) },
                    onHover: { hovering in hoverChanged(item: item, hovering: hovering) },
                    prepareDrag: { prepareDrag(item: item) }, cardWidth: cardWidth
                )
                .transition(OCDesignTokens.Motion.slideTransition(edge: .trailing, reduceMotion: reduceMotion))
            }
            overflowRow
        }
        .padding(OCDesignTokens.Geometry.paddingS)
        .frame(width: cardWidth)
        .animation(
            OCDesignTokens.Motion.cardAnimation(reduceMotion: reduceMotion),
            value: model.items.map { $0.id })
    }

    private var overflowRow: some View {
        Group {
            if !model.overflowItems.isEmpty {
                Button {
                    model.expandedOverflow.toggle()
                } label: {
                    Text(String(format: OCOverlayStrings.more, String(model.overflowItems.count)))
                        .font(OCDesignTokens.Font.callout)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(OCOverlayStrings.showAll)
                if model.expandedOverflow {
                    ForEach(model.overflowItems) { item in
                        QAOCardView(
                            item: item,
                            isNewest: false,
                            isFocused: item.id == model.focusedItemID,
                            onAction: { onAction($0, item) },
                            onHover: { hovering in hoverChanged(item: item, hovering: hovering) },
                            prepareDrag: { prepareDrag(item: item) }, cardWidth: cardWidth)
                    }
                }
            }
        }
    }

    private func hoverChanged(item: QAOItem, hovering: Bool) {
        if hovering {
            model.hovering.insert(item.id)
        } else {
            model.hovering.remove(item.id)
        }
    }

    private func prepareDrag(item: QAOItem) -> FileDragTransfer? {
        do {
            return try model.prepareDrag(id: item.id, resolving: dragURL)
        } catch {
            model.onError?((error as? OCError) ?? OCError(code: .outputFailed, recovery: .retry))
            return nil
        }
    }
}
