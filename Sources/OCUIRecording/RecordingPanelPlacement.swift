import CoreGraphics
import OCCore
import OCDesign

/// Presentation geometry for recording controls on the supplied display
/// rather than the screen currently holding keyboard focus (REC-06/11).
public enum RecordingPanelPlacement {
    public static func frame(size: CGSize, position: RecordingHUDPosition, bounds: CGRect) -> CGRect {
        let margin = CGFloat(OCDesignTokens.Geometry.paddingL)
        let origin: CGPoint =
            switch position {
            case .topLeft: CGPoint(x: bounds.minX + margin, y: bounds.maxY - size.height - margin)
            case .topRight: CGPoint(x: bounds.maxX - size.width - margin, y: bounds.maxY - size.height - margin)
            case .bottomLeft: CGPoint(x: bounds.minX + margin, y: bounds.minY + margin)
            case .bottomRight: CGPoint(x: bounds.maxX - size.width - margin, y: bounds.minY + margin)
            }
        return clamped(CGRect(origin: origin, size: size), to: bounds)
    }

    public static func clamped(_ frame: CGRect, to bounds: CGRect) -> CGRect {
        CGRect(
            x: min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width)),
            y: min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height)),
            width: frame.width, height: frame.height)
    }
}
