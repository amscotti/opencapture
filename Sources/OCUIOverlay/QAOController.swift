import AppKit
import Foundation
import OCDesign
import OCPlatform
import OCSettings
import Observation
import SwiftUI

/// QAO panel: non-activating by default; the explicit Focus overlays
/// command makes it key, and focused cards handle their shortcuts.
/// Esc resigns key (returning focus) without closing any card.
final class QAOPanel: NSPanel {
    weak var model: QAOModel?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func becomeKey() {
        super.becomeKey()
        model?.panelKey = true
    }

    override func resignKey() {
        super.resignKey()
        model?.panelKey = false
    }

    override func keyDown(with event: NSEvent) {
        guard let model, handleKey(event, model: model) else {
            super.keyDown(with: event)
            return
        }
    }

    override func swipe(with event: NSEvent) {
        if let content = contentView,
            let match = SwipeDismissNSView.target(in: content, windowPoint: event.locationInWindow)
        {
            match.onSwipe?()
        } else {
            super.swipe(with: event)
        }
    }

    private func handleKey(_ event: NSEvent, model: QAOModel) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 53 {  // Esc resigns key; cards stay open.
            model.panelKey = false
            resignKey()
            return true
        }
        if event.keyCode == 48 {  // Tab cycles focus through all cards.
            model.cycleFocus(forward: !flags.contains(.shift))
            return true
        }
        if event.keyCode == 49 {  // Space previews the focused card (plays movies).
            let focused = focusedItem(model)
            model.onAction?(focused?.isMovie == true ? .playMovie : .preview, focused)
            return true
        }
        let item = focusedItem(model)
        if event.keyCode == 51, flags == .command, item?.autoSaved == true, item?.savedURL != nil {
            model.onAction?(.trash, item)
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "c", item?.isMovie == false {
            model.onAction?(.ocr, item)
            return true
        }
        guard flags == .command, let characters = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        return handleCommand(characters, model: model)
    }

    private func handleCommand(_ characters: String, model: QAOModel) -> Bool {
        switch characters {
        case "c":
            let focused = focusedItem(model)
            model.onAction?(focused?.isMovie == true ? .copyFile : .copyImage, focused)
            return true
        case "s":
            model.onAction?(.save, focusedItem(model))
            return true
        case "w":
            model.onAction?(.close, focusedItem(model))
            return true
        case "e":
            // ⌘E edits the focused card: Studio for movies, Annotate
            // for images.
            let focused = focusedItem(model)
            model.onAction?(focused?.isMovie == true ? .openInStudio : .annotate, focused)
            return true
        case "p":
            guard let focused = focusedItem(model), !focused.isMovie else { return false }
            model.onAction?(.pin, focused)
            return true
        default:
            return false
        }
    }

    private func focusedItem(_ model: QAOModel) -> QAOItem? {
        guard let id = model.focusedItemID else {
            return nil
        }
        return model.item(id: id)
    }
}

/// Presents the card stack in one corner-positioned panel and the
/// Space-preview window. Positioning derives from settings on every
/// refresh; nothing about placement persists separately.
@MainActor
public final class QAOController {
    private let model: QAOModel
    private let onAction: (QAOAction, QAOItem?) -> Void
    private let dragURL: (QAOItem) -> URL?
    private var panel: QAOPanel?
    private var hosting: NSHostingView<QAOStackView>?
    private var viewport: NSScrollView?
    private var placement: Placement?
    private var observationGeneration = 0
    private var previewWindow: NSWindow?
    /// Newest item already announced to assistive tech. Cards appear
    /// non-activating, so each new capture announces once rather than
    /// on every repositioning refresh.
    private var announcedItemID: QAOItem.ID?

    private struct Placement {
        let corner: QAOCorner
        let displays: [DisplaySnapshot]
        let activeDisplayID: UInt32?
        let cardWidth: Double
    }

    public init(
        model: QAOModel, onAction: @escaping (QAOAction, QAOItem?) -> Void, dragURL: @escaping (QAOItem) -> URL?
    ) {
        self.model = model
        self.onAction = onAction
        self.dragURL = dragURL
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Panel window ID for capture self-exclusion, when visible.
    public var windowNumber: UInt32? {
        guard let panel, panel.isVisible else {
            return nil
        }
        return UInt32(bitPattern: Int32(truncatingIfNeeded: panel.windowNumber))
    }

    /// Shows or repositions the stack for the current items and
    /// settings. Hides when the stack is empty or overlays are hidden.
    public func refresh(
        corner: QAOCorner, displays: [DisplaySnapshot], activeDisplayID: UInt32?,
        cardWidth: Double = QAOCardSize.regular.panelWidth
    ) {
        placement = Placement(
            corner: corner, displays: displays, activeDisplayID: activeDisplayID, cardWidth: cardWidth)
        layoutAndObserve()
    }

    /// Model-side auto-close and overflow changes must update the actual
    /// window too, including ordering an empty panel out of the way.
    private func layoutAndObserve() {
        observationGeneration += 1
        let generation = observationGeneration
        withObservationTracking {
            _ = model.expandedOverflow
            layout()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.observationGeneration == generation else {
                    return
                }
                self.layoutAndObserve()
            }
        }
    }

    private func layout() {
        guard !model.items.isEmpty, !model.overlaysHidden else {
            panel?.orderOut(nil)
            model.panelKey = false
            return
        }
        guard let placement else {
            return
        }
        let panel = ensurePanel(cardWidth: placement.cardWidth)
        let target =
            placement.displays.first { $0.displayID == placement.activeDisplayID }
            ?? placement.displays.first { $0.isMain } ?? placement.displays.first
        guard let target else {
            return
        }
        let available = target.visibleFrame.insetBy(
            dx: OCDesignTokens.Geometry.paddingL, dy: OCDesignTokens.Geometry.paddingL)
        hosting?.layoutSubtreeIfNeeded()
        let contentSize = NSSize(width: placement.cardWidth, height: max(hosting?.fittingSize.height ?? 120, 1))
        hosting?.setFrameSize(contentSize)
        let size = NSSize(width: placement.cardWidth, height: min(contentSize.height, max(available.height, 1)))
        viewport?.hasVerticalScroller = contentSize.height > size.height
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: placement.corner, size: size, displayFrame: target.visibleFrame))
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        announceNewestCard(on: panel)
    }

    /// Announces a newly arrived card ("Captured …. Overlay
    /// available.") exactly once per capture. Repositioning refreshes
    /// for the same stack stay silent.
    private func announceNewestCard(on panel: QAOPanel) {
        guard let newest = model.items.first, newest.id != announcedItemID else {
            return
        }
        announcedItemID = newest.id
        let message = String(format: OCOverlayStrings.announcedCapture, newest.filename)
        NSAccessibility.post(
            element: panel, notification: .announcementRequested,
            userInfo: [.announcement: message])
    }

    /// Explicit keyboard focus for the cards (Focus overlays command).
    public func focus() {
        guard let panel, panel.isVisible else {
            return
        }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    public func hide() {
        panel?.orderOut(nil)
        model.panelKey = false
    }

    /// Temporarily hides every overlay (QAO-09); un-hide re-shows the
    /// surviving stack through the normal refresh path.
    public func setOverlaysHidden(_ hidden: Bool) {
        model.overlaysHidden = hidden
        if hidden {
            panel?.orderOut(nil)
            model.panelKey = false
        }
    }

    /// Anchor view for the share picker and other popovers.
    public var anchorView: NSView? {
        panel?.contentView
    }

    public func showPreview(image: NSImage, title: String) {
        closePreview()
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false)
        window.contentView = imageView
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false
        previewWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    public func closePreview() {
        previewWindow?.orderOut(nil)
        previewWindow = nil
    }

    // MARK: - Private

    private func ensurePanel(cardWidth: Double) -> QAOPanel {
        if let panel {
            if hosting?.rootView.cardWidth != cardWidth {
                hosting?.rootView = QAOStackView(
                    model: model, onAction: onAction, dragURL: dragURL, cardWidth: cardWidth)
            }
            return panel
        }
        let view = QAOStackView(model: model, onAction: onAction, dragURL: dragURL, cardWidth: cardWidth)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = [.intrinsicContentSize]
        let viewport = NSScrollView()
        viewport.drawsBackground = false
        viewport.borderType = .noBorder
        viewport.scrollerStyle = .overlay
        viewport.autohidesScrollers = true
        viewport.documentView = hosting
        let panel = QAOPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.model = model
        panel.contentView = viewport
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The window stays shadowless (a transparent panel must not
        // cast a frame shadow); each card carries the shadow token.
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        self.panel = panel
        self.hosting = hosting
        self.viewport = viewport
        return panel
    }

    private func origin(for corner: QAOCorner, size: NSSize, displayFrame: CGRect) -> NSPoint {
        let margin: CGFloat = OCDesignTokens.Geometry.paddingL
        switch corner {
        case .topLeft:
            return NSPoint(x: displayFrame.minX + margin, y: displayFrame.maxY - margin - size.height)
        case .topRight:
            return NSPoint(x: displayFrame.maxX - margin - size.width, y: displayFrame.maxY - margin - size.height)
        case .bottomLeft:
            return NSPoint(x: displayFrame.minX + margin, y: displayFrame.minY + margin)
        case .bottomRight:
            return NSPoint(x: displayFrame.maxX - margin - size.width, y: displayFrame.minY + margin)
        }
    }
}
