import AppKit
import CoreGraphics
import OCCore
import OCDesign
import OCPlatform
import SwiftUI

/// One display's capture surface: frozen still (or live dim), selection
/// chrome, loupe, readout, and toolbar. Desktop-coordinate truth lives
/// in the model; this view converts to local points for drawing.
public struct CaptureOverlayView: View {
    @Bindable var model: SelectionModel
    let display: DisplaySnapshot
    private let frozenImage: NSImage?
    @State private var dragActive = false
    @State private var loupeImage: NSImage?
    @State private var loupeLocal: CGPoint?

    public init(model: SelectionModel, display: DisplaySnapshot) {
        self.model = model
        self.display = display
        self.frozenImage = model.frozenFrames[display.displayID].map {
            NSImage(cgImage: $0, size: display.frame.size)
        }
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                backgroundLayer(size: proxy.size)
                dimLayer(size: proxy.size)
                highlightLayer
                selectionLayer
                crosshairLayer
                loupeLayer(size: proxy.size)
                readoutLayer(size: proxy.size)
                badgeLayer
                toolbarLayer(size: proxy.size)
            }
            .coordinateSpace(name: "overlay")
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(selectionDrag)
            .onContinuousHover { phase in
                switch phase {
                case .active(let local):
                    hoverChanged(to: local)
                case .ended:
                    hoverEnded()
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: - Layers

    private func backgroundLayer(size: CGSize) -> some View {
        Group {
            if let frozenImage {
                Image(nsImage: frozenImage)
                    .resizable()
                    .frame(width: size.width, height: size.height)
            } else {
                Color.clear
            }
        }
    }

    private func dimLayer(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            context.fill(
                Path(CGRect(origin: .zero, size: canvasSize)),
                with: .color(OCDesignTokens.Color.overlayDimColor(opacity: model.overlayDimOpacity)))
            if model.isRegionMode, let selection = localSelection {
                context.blendMode = .destinationOut
                context.fill(Path(selection), with: .color(.white))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private var highlightLayer: some View {
        Group {
            if model.mode == .window, let hover = model.hoverAppKit,
                let frame = model.hoveredWindowAppKit(at: hover)
            {
                let local = model.desktopToLocal(frame, in: display)
                RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                    .stroke(OCDesignTokens.Color.accentPrimary, lineWidth: 2)
                    .frame(width: local.width, height: local.height)
                    .position(x: local.midX, y: local.midY)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Selection border: 2 physical pixels white-outer plus 1 physical
    /// pixel accent-inner, converted by this display's scale. The inner
    /// rect insets by exactly the outer width so the rings sit adjacent.
    private var selectionLayer: some View {
        Group {
            if model.isRegionMode, let selection = localSelection {
                ZStack {
                    Rectangle()
                        .stroke(.white, lineWidth: borderOuterWidth)
                    Rectangle()
                        .stroke(OCDesignTokens.Color.accentPrimary, lineWidth: borderInnerWidth)
                        .padding(borderOuterWidth)
                }
                .frame(width: selection.width, height: selection.height)
                .position(x: selection.midX, y: selection.midY)
                .allowsHitTesting(false)
                if model.phase == .refine {
                    SelectionHandlesView(selection: selection) { handle, local in
                        moveHandle(handle, to: local)
                    }
                }
            }
        }
    }

    private var crosshairLayer: some View {
        Group {
            if showCrosshair, let hover = localHover {
                CrosshairLines(point: hover)
            }
        }
    }

    private func loupeLayer(size: CGSize) -> some View {
        Group {
            if let loupe = loupeImage, let center = loupePlacedCenter(size: size) {
                LoupeView(image: loupe)
                    .position(center)
                    .allowsHitTesting(false)
            }
        }
    }

    private func readoutLayer(size: CGSize) -> some View {
        Group {
            if let hover = localHover, !model.readoutText().isEmpty {
                ReadoutChip(text: model.readoutText())
                    .position(chipPosition(near: hover, size: size))
                    .allowsHitTesting(false)
            }
        }
    }

    private var badgeLayer: some View {
        Group {
            if model.freezeBadgeVisible, model.mode == .area || model.mode == .display {
                VStack {
                    Text(OCOverlayStrings.frozenBadge)
                        .font(OCDesignTokens.Font.readout)
                        .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                        .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
                        .background(HUDBackground())
                        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
                        .padding(.top, OCDesignTokens.Geometry.paddingM)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func toolbarLayer(size: CGSize) -> some View {
        Group {
            if model.hoverDisplayID == display.displayID || model.hoverDisplayID == nil {
                VStack {
                    Spacer()
                    OverlayToolbar(model: model, containerSize: size)
                        .padding(.bottom, OCDesignTokens.Geometry.paddingL * 2)
                }
                .frame(width: size.width)
            }
        }
    }

    // MARK: - Derived values

    private var localSelection: CGRect? {
        guard let selection = model.selectionAppKit else {
            return nil
        }
        let local = model.desktopToLocal(selection, in: display)
        guard local.intersects(CGRect(origin: .zero, size: display.frame.size)) else {
            return nil
        }
        return local
    }

    private var localHover: CGPoint? {
        guard let hover = model.hoverAppKit, display.frame.contains(hover) else {
            return nil
        }
        return CGPoint(x: hover.x - display.frame.minX, y: display.frame.maxY - hover.y)
    }

    private var showCrosshair: Bool {
        model.commandHeld || model.phase == .dragging
    }

    private var accessibilitySummary: String {
        if let selection = model.selectionAppKit, OCGeometry.isNonEmptyCaptureRect(selection) {
            return model.readoutText()
        }
        return OCOverlayStrings.magnifier
    }

    private func loupePlacedCenter(size: CGSize) -> CGPoint? {
        guard let hover = localHover ?? loupeLocal else {
            return nil
        }
        let radius = LoupeView.diameter / 2 + 16
        var center = CGPoint(x: hover.x + radius, y: hover.y - radius)
        if center.x + LoupeView.diameter / 2 > size.width {
            center.x = hover.x - radius
        }
        if center.y - LoupeView.diameter / 2 < 0 {
            center.y = hover.y + radius
        }
        return center
    }

    private func chipPosition(near hover: CGPoint, size: CGSize) -> CGPoint {
        var point = CGPoint(x: hover.x + 16, y: hover.y + 28)
        point.x = min(max(point.x, 60), size.width - 60)
        point.y = min(max(point.y, 16), size.height - 16)
        return point
    }

    // MARK: - Input

    private var selectionDrag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if !dragActive {
                    dragActive = true
                    model.pointerDown(at: value.startLocation, in: display)
                }
                model.pointerDragged(to: value.location, in: display)
                hoverChanged(to: value.location)
            }
            .onEnded { value in
                dragActive = false
                model.pointerDragged(to: value.location, in: display)
                model.pointerUp(
                    controlHeld: NSEvent.modifierFlags.contains(.control),
                    shiftHeld: NSEvent.modifierFlags.contains(.shift))
            }
    }

    private func hoverChanged(to local: CGPoint) {
        model.pointerMoved(to: local, in: display)
        updateLoupe(at: local)
    }

    private func hoverEnded() {
        loupeImage = nil
        loupeLocal = nil
    }

    private func updateLoupe(at local: CGPoint) {
        loupeLocal = local
        guard model.isRegionMode else {
            loupeImage = nil
            return
        }
        let scale = CGFloat(display.scale)
        let center = CGPoint(x: local.x * scale, y: local.y * scale)
        if let sampled = LoupeSampler.sample(
            frozen: model.frozenFrames[display.displayID],
            centerPixels: center,
            diameter: LoupeView.diameter * scale,
            zoom: 8)
        {
            loupeImage = NSImage(cgImage: sampled, size: NSSize(width: LoupeView.diameter, height: LoupeView.diameter))
        } else {
            loupeImage = nil
        }
    }

    // MARK: - Handles
}

/// Border widths and handle helpers live in an extension so the view
/// body stays under the body-length rule.
extension CaptureOverlayView {
    fileprivate func moveHandle(_ handle: ResizeHandle, to local: CGPoint) {
        guard let current = model.selectionAppKit else {
            return
        }
        // Convert the local drag point back to desktop coordinates.
        let desktop = model.localToDesktop(local, in: display)
        model.setSelection(handle.apply(to: current, draggedTo: desktop))
    }

    fileprivate var borderOuterWidth: Double {
        OCDesignTokens.SelectionBorder.points(
            physicalPixels: OCDesignTokens.SelectionBorder.outerPhysicalPixels,
            scale: display.scale)
    }

    fileprivate var borderInnerWidth: Double {
        OCDesignTokens.SelectionBorder.points(
            physicalPixels: OCDesignTokens.SelectionBorder.innerPhysicalPixels,
            scale: display.scale)
    }
}
