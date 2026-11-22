import CoreGraphics
import OCDesign
import SwiftUI

/// The eight draggable resize handles over a refined selection.
struct SelectionHandlesView: View {
    let selection: CGRect
    let onMove: (ResizeHandle, CGPoint) -> Void

    var body: some View {
        ForEach(ResizeHandle.allCases, id: \.self) { handle in
            Circle()
                .fill(OCDesignTokens.Color.handleFill)
                .frame(
                    width: OCDesignTokens.Editor.handleSize,
                    height: OCDesignTokens.Editor.handleSize
                )
                .ocShadow(OCDesignTokens.Shadow.soft)
                .frame(
                    width: OCDesignTokens.Geometry.hitTargetMinimum,
                    height: OCDesignTokens.Geometry.hitTargetMinimum
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(coordinateSpace: .named("overlay"))
                        .onChanged { value in
                            onMove(handle, value.location)
                        }
                )
                .accessibilityLabel(handle.accessibilityLabel)
                .position(handle.point(in: selection))
        }
    }
}

/// Full-length 1px crosshair lines through a point.
struct CrosshairLines: View {
    let point: CGPoint

    var body: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: point.y))
                path.addLine(to: CGPoint(x: proxy.size.width, y: point.y))
                path.move(to: CGPoint(x: point.x, y: 0))
                path.addLine(to: CGPoint(x: point.x, y: proxy.size.height))
            }
            .stroke(.white.opacity(0.7), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// Rounded loupe with a white border and a center reticle.
public struct LoupeView: View {
    public static let diameter: CGFloat = 120
    let image: NSImage

    public init(image: NSImage) {
        self.image = image
    }

    public var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .frame(width: Self.diameter, height: Self.diameter)
            Path { path in
                path.move(to: CGPoint(x: Self.diameter / 2 - 8, y: Self.diameter / 2))
                path.addLine(to: CGPoint(x: Self.diameter / 2 + 8, y: Self.diameter / 2))
                path.move(to: CGPoint(x: Self.diameter / 2, y: Self.diameter / 2 - 8))
                path.addLine(to: CGPoint(x: Self.diameter / 2, y: Self.diameter / 2 + 8))
            }
            .stroke(.white, lineWidth: 1)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
        .overlay(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM).stroke(.white, lineWidth: 2)
        )
        .accessibilityLabel(OCOverlayStrings.magnifier)
    }
}

/// Numeric readout chip next to the cursor.
struct ReadoutChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(OCDesignTokens.Font.readout)
            .foregroundStyle(.white)
            .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
            .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
            .background(OCDesignTokens.Color.readoutChip)
            .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
    }
}

/// The eight resize handles and their rect arithmetic (desktop points).
enum ResizeHandle: CaseIterable, Hashable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    /// Handle anchor in a local selection rect.
    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    /// Moves this handle's edges to the dragged desktop point. Local
    /// top/bottom map to desktop maxY/minY (opposite y direction).
    /// Clamps dragged edges against the opposite anchor edge so width
    /// and height remain >= 1 without sliding the anchor.
    func apply(to rect: CGRect, draggedTo point: CGPoint) -> CGRect {
        var next = rect
        switch self {
        case .topLeft:
            let left = min(point.x, rect.maxX - 1)
            next.origin.x = left
            next.size.width = rect.maxX - left
            next.size.height = max(1, point.y - rect.minY)
        case .top:
            next.size.height = max(1, point.y - rect.minY)
        case .topRight:
            next.size.width = max(1, point.x - rect.minX)
            next.size.height = max(1, point.y - rect.minY)
        case .right:
            next.size.width = max(1, point.x - rect.minX)
        case .bottomRight:
            next.size.width = max(1, point.x - rect.minX)
            let bottom = min(point.y, rect.maxY - 1)
            next.origin.y = bottom
            next.size.height = rect.maxY - bottom
        case .bottom:
            let bottom = min(point.y, rect.maxY - 1)
            next.origin.y = bottom
            next.size.height = rect.maxY - bottom
        case .bottomLeft:
            let left = min(point.x, rect.maxX - 1)
            next.origin.x = left
            next.size.width = rect.maxX - left
            let bottom = min(point.y, rect.maxY - 1)
            next.origin.y = bottom
            next.size.height = rect.maxY - bottom
        case .left:
            let left = min(point.x, rect.maxX - 1)
            next.origin.x = left
            next.size.width = rect.maxX - left
        }
        return next
    }

    var accessibilityLabel: String {
        switch self {
        case .topLeft: return OCOverlayStrings.handleTopLeft
        case .top: return OCOverlayStrings.handleTop
        case .topRight: return OCOverlayStrings.handleTopRight
        case .right: return OCOverlayStrings.handleRight
        case .bottomRight: return OCOverlayStrings.handleBottomRight
        case .bottom: return OCOverlayStrings.handleBottom
        case .bottomLeft: return OCOverlayStrings.handleBottomLeft
        case .left: return OCOverlayStrings.handleLeft
        }
    }
}
