import CoreGraphics
import Foundation

/// Maps canvas coordinates (top-left-origin base pixels, possibly
/// starting outside the base when objects expand the canvas) to view
/// coordinates of the displayed image, through the proxy scale, zoom,
/// and the image origin inside the view. Both spaces grow downward.
public struct CanvasGeometry: Sendable, Equatable {
    public var extent: CGRect
    public var imageSize: CGSize
    public var proxyScale: Double
    public var zoom: Double
    public var imageOrigin: CGPoint

    public init(extent: CGRect, imageSize: CGSize, proxyScale: Double, zoom: Double, imageOrigin: CGPoint) {
        self.extent = extent
        self.imageSize = imageSize
        self.proxyScale = proxyScale
        self.zoom = zoom
        self.imageOrigin = imageOrigin
    }

    public var scale: Double {
        proxyScale * zoom
    }

    public var displayedSize: CGSize {
        CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    public func canvasToView(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: imageOrigin.x + (point.x - extent.minX) * scale,
            y: imageOrigin.y + (point.y - extent.minY) * scale)
    }

    public func viewToCanvas(_ point: CGPoint) -> CGPoint {
        guard scale > 0 else {
            return CGPoint(x: extent.minX, y: extent.minY)
        }
        return CGPoint(
            x: extent.minX + (point.x - imageOrigin.x) / scale,
            y: extent.minY + (point.y - imageOrigin.y) / scale)
    }

    public func canvasRectToView(_ rect: CGRect) -> CGRect {
        let standard = rect.standardized
        let origin = canvasToView(standard.origin)
        return CGRect(
            x: origin.x, y: origin.y,
            width: standard.width * scale, height: standard.height * scale)
    }
}
