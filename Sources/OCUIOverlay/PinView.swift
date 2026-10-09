import AppKit
import OCDesign
import SwiftUI

/// One pin's view state. Size and opacity are view state — the source
/// asset pixels are never modified. Opacity here is state for wheel
/// stepping and persistence; the panel's alphaValue renders it (the
/// view applies no `.opacity`, which would square the value).
@Observable
@MainActor
public final class PinViewModel {
    public let id: UUID
    public let image: NSImage
    public let name: String
    public var opacity: Double
    public var locked: Bool
    public var showsBorder: Bool
    public var showsShadow: Bool
    public var cornerRadius: Double

    public init(
        id: UUID, image: NSImage, name: String, opacity: Double, locked: Bool,
        showsBorder: Bool, showsShadow: Bool, cornerRadius: Double
    ) {
        self.id = id
        self.image = image
        self.name = name
        self.opacity = opacity
        self.locked = locked
        self.showsBorder = showsBorder
        self.showsShadow = showsShadow
        self.cornerRadius = cornerRadius
    }
}

/// Pin actions, handled by the session through the manager callback.
/// The view never touches the clipboard, disk, or recognition itself.
public enum PinAction {
    case copy
    case saveAs
    case annotate
    case ocr
    case close
    case toggleLock
}

/// Pinned screenshot content (PIN-01/02/07): borderless image, hairline
/// border and shadow per appearance prefs, hover controls (lock/close),
/// drag-to-move affordance note, and the pin context menu. A locked pin
/// shows its click-through badge; its own controls cannot receive
/// clicks, so unlocking happens through the menu command.
public struct PinView: View {
    @Bindable var model: PinViewModel
    let onAction: (PinAction) -> Void
    @State private var hovering = false

    public init(model: PinViewModel, onAction: @escaping (PinAction) -> Void) {
        self.model = model
        self.onAction = onAction
    }

    public var body: some View {
        // Opacity renders once via the panel's alphaValue (see
        // PinWindowController.setOpacity). No `.opacity` here: applying
        // it again would square the effective value.
        Image(nsImage: model.image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: model.cornerRadius))
            .overlay(border)
            .overlay(alignment: .topTrailing) { hoverControls }
            .overlay(alignment: .bottom) { lockedBadge }
            .shadow(
                color: model.showsShadow ? .black.opacity(0.3) : .clear,
                radius: model.showsShadow ? 12 : 0, x: 0, y: 4
            )
            .onHover { hovering = $0 }
            .contextMenu {
                Button(OCOverlayStrings.pinCopy) { onAction(.copy) }
                Button(OCOverlayStrings.pinSaveAs) { onAction(.saveAs) }
                Button(OCOverlayStrings.pinAnnotate) { onAction(.annotate) }
                Button(OCOverlayStrings.pinOCR) { onAction(.ocr) }
                Divider()
                Button(model.locked ? OCOverlayStrings.pinUnlock : OCOverlayStrings.pinLock) {
                    onAction(.toggleLock)
                }
                Button(OCOverlayStrings.pinClose) { onAction(.close) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.name)
    }

    private var border: some View {
        Group {
            if model.showsBorder {
                RoundedRectangle(cornerRadius: model.cornerRadius)
                    .stroke(Color.primary.opacity(0.2), lineWidth: 1)
            }
        }
    }

    private var hoverControls: some View {
        Group {
            if hovering, !model.locked {
                HStack(spacing: 2) {
                    Button {
                        onAction(.toggleLock)
                    } label: {
                        Label(OCOverlayStrings.pinLock, systemImage: "lock")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
                    .help(OCOverlayStrings.pinLock)
                    .accessibilityLabel(OCOverlayStrings.pinLock)
                    Button {
                        onAction(.close)
                    } label: {
                        Label(OCOverlayStrings.pinClose, systemImage: "xmark")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
                    .help(OCOverlayStrings.pinClose)
                    .accessibilityLabel(OCOverlayStrings.pinClose)
                }
                .padding(OCDesignTokens.Geometry.paddingXS)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
                .padding(OCDesignTokens.Geometry.paddingXS)
            }
        }
    }

    private var lockedBadge: some View {
        Group {
            if model.locked {
                Text(OCOverlayStrings.pinLockedBadge)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                    .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
                    .background(OCDesignTokens.Color.readoutChip, in: Capsule())
                    .padding(.bottom, OCDesignTokens.Geometry.paddingS)
            }
        }
    }
}
