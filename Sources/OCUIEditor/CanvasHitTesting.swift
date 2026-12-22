import CoreGraphics
import Foundation
import OCAnnotation

/// Resize handles for the selected object. Rect-based objects expose
/// eight handles; arrows and lines expose their two endpoints; counters
/// and pencil strokes move but do not resize.
public enum ObjectHandle: Sendable, Hashable, Equatable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
    case lineStart
    case lineEnd
}

extension ObjectHandle {
    /// Which rect edges this handle moves. Line endpoints move no
    /// edges: they drag points, not rects.
    var movesMinX: Bool {
        self == .topLeft || self == .left || self == .bottomLeft
    }

    var movesMaxX: Bool {
        self == .topRight || self == .right || self == .bottomRight
    }

    var movesMinY: Bool {
        self == .topLeft || self == .top || self == .topRight
    }

    var movesMaxY: Bool {
        self == .bottomLeft || self == .bottom || self == .bottomRight
    }

    var movesEdges: Bool {
        movesMinX || movesMaxX || movesMinY || movesMaxY
    }
}

/// Crop overlay handles: four corners plus four edges.
public enum CropHandle: Sendable, Hashable, Equatable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

/// Pure handle geometry: positions, hit-testing, and resize math shared
/// by the canvas controller and its tests.
public enum CanvasHitTesting {
    /// Handle anchor positions for an object in canvas coordinates.
    /// Nil for objects without handles.
    public static func handles(for object: AnnotationObject) -> [(ObjectHandle, CGPoint)] {
        switch object {
        case .arrow(_, let payload):
            return [(.lineStart, payload.start.cgPoint), (.lineEnd, payload.end.cgPoint)]
        case .line(_, let payload):
            return [(.lineStart, payload.start.cgPoint), (.lineEnd, payload.end.cgPoint)]
        case .shape(_, let payload):
            return rectHandles(payload.rect.cgRect)
        case .highlighter(_, let payload):
            return rectHandles(payload.rect.cgRect)
        case .text(_, let payload):
            return rectHandles(payload.frame.cgRect)
        case .spotlight(_, let payload):
            return rectHandles(payload.rect.cgRect)
        case .obscure(_, let payload):
            return rectHandles(payload.rect.cgRect)
        case .image(_, let payload):
            return rectHandles(payload.rect.cgRect)
        case .pencil, .counter, .unknown:
            return []
        }
    }

    /// Returns the stored un-expanded geometry rect for rect-based objects,
    /// avoiding stroke-width growth feedback during handle resize drags.
    public static func geometryRect(for object: AnnotationObject) -> CGRect? {
        switch object {
        case .shape(_, let payload):
            return payload.rect.cgRect
        case .highlighter(_, let payload):
            return payload.rect.cgRect
        case .text(_, let payload):
            return payload.frame.cgRect
        case .spotlight(_, let payload):
            return payload.rect.cgRect
        case .obscure(_, let payload):
            return payload.rect.cgRect
        case .image(_, let payload):
            return payload.rect.cgRect
        default:
            return object.bounds
        }
    }

    public static func rectHandles(_ rect: CGRect) -> [(ObjectHandle, CGPoint)] {
        let standard = rect.standardized
        return [
            (.topLeft, CGPoint(x: standard.minX, y: standard.minY)),
            (.top, CGPoint(x: standard.midX, y: standard.minY)),
            (.topRight, CGPoint(x: standard.maxX, y: standard.minY)),
            (.right, CGPoint(x: standard.maxX, y: standard.midY)),
            (.bottomRight, CGPoint(x: standard.maxX, y: standard.maxY)),
            (.bottom, CGPoint(x: standard.midX, y: standard.maxY)),
            (.bottomLeft, CGPoint(x: standard.minX, y: standard.maxY)),
            (.left, CGPoint(x: standard.minX, y: standard.midY)),
        ]
    }

    public static func cropHandles(_ rect: CGRect) -> [(CropHandle, CGPoint)] {
        let standard = rect.standardized
        return [
            (.topLeft, CGPoint(x: standard.minX, y: standard.minY)),
            (.top, CGPoint(x: standard.midX, y: standard.minY)),
            (.topRight, CGPoint(x: standard.maxX, y: standard.minY)),
            (.right, CGPoint(x: standard.maxX, y: standard.midY)),
            (.bottomRight, CGPoint(x: standard.maxX, y: standard.maxY)),
            (.bottom, CGPoint(x: standard.midX, y: standard.maxY)),
            (.bottomLeft, CGPoint(x: standard.minX, y: standard.maxY)),
            (.left, CGPoint(x: standard.minX, y: standard.midY)),
        ]
    }

    /// Hit-tests handles within `slop` canvas units of `point`.
    public static func hitHandle(
        at point: CGPoint, handles: [(ObjectHandle, CGPoint)], slop: Double
    ) -> ObjectHandle? {
        handles.first { distance($0.1, point) <= slop }?.0
    }

    public static func hitCropHandle(
        at point: CGPoint, rect: CGRect, slop: Double
    ) -> CropHandle? {
        cropHandles(rect).first { distance($0.1, point) <= slop }?.0
    }

    private static func distance(_ first: CGPoint, _ second: CGPoint) -> Double {
        let deltaX = first.x - second.x
        let deltaY = first.y - second.y
        return (deltaX * deltaX + deltaY * deltaY).squareRoot()
    }

    /// Returns the aspect ratio (width / height) to preserve during a
    /// handle drag. Locked image overlays preserve their starting aspect
    /// ratio on all handles; unlocked images and other rect objects only
    /// constrain to 1:1 square when Shift is held.
    public static func resizeAspectRatio(
        for object: AnnotationObject, startingRect: CGRect, shiftHeld: Bool
    ) -> Double? {
        if case .image(_, let payload) = object, payload.lockAspectRatio {
            let standard = startingRect.standardized
            guard standard.width > 0, standard.height > 0 else {
                return nil
            }
            return Double(standard.width / standard.height)
        }
        return shiftHeld ? 1.0 : nil
    }

    /// Resizes `rect` by dragging `handle` to `pointer`. The opposite
    /// edge stays fixed; ⇧ squares the result.
    public static func resize(
        rect: CGRect, handle: ObjectHandle, to pointer: CGPoint, square: Bool
    ) -> CGRect {
        resize(rect: rect, handle: handle, to: pointer, aspectRatio: square ? 1 : nil)
    }

    /// Resizes `rect` by dragging `handle` to `pointer`, preserving `aspectRatio`
    /// (width / height) when non-nil. Corner drags keep the opposite corner fixed;
    /// edge drags fix the opposite edge and center orthogonally.
    public static func resize(
        rect: CGRect, handle: ObjectHandle, to pointer: CGPoint, aspectRatio: Double?
    ) -> CGRect {
        let standard = rect.standardized
        guard handle.movesEdges else {
            return standard
        }
        let ratio = aspectRatio.flatMap { ($0.isFinite && $0 > 0) ? CGFloat($0) : nil }
        let next: CGRect
        if let anchor = oppositeCornerAnchor(for: handle, in: standard) {
            let deltaX = pointer.x - anchor.x
            let deltaY = pointer.y - anchor.y
            var width = abs(deltaX)
            var height = abs(deltaY)
            if let ratio {
                if width / ratio >= height {
                    height = width / ratio
                } else {
                    width = height * ratio
                }
            }
            let originX = deltaX >= 0 ? anchor.x : anchor.x - width
            let originY = deltaY >= 0 ? anchor.y : anchor.y - height
            next = CGRect(x: originX, y: originY, width: width, height: height)
        } else if handle == .left || handle == .right {
            let anchorX = handle == .left ? standard.maxX : standard.minX
            let deltaX = pointer.x - anchorX
            let width = abs(deltaX)
            let height = ratio.map { width / $0 } ?? standard.height
            let originX = deltaX >= 0 ? anchorX : anchorX - width
            let originY = ratio == nil ? standard.minY : standard.midY - height / 2
            next = CGRect(x: originX, y: originY, width: width, height: height)
        } else {
            let anchorY = handle == .top ? standard.maxY : standard.minY
            let deltaY = pointer.y - anchorY
            let height = abs(deltaY)
            let width = ratio.map { height * $0 } ?? standard.width
            let originX = ratio == nil ? standard.minX : standard.midX - width / 2
            let originY = deltaY >= 0 ? anchorY : anchorY - height
            next = CGRect(x: originX, y: originY, width: width, height: height)
        }
        let fixed = next.standardized
        guard fixed.width >= 2, fixed.height >= 2 else {
            return standard
        }
        return fixed
    }

    private static func oppositeCornerAnchor(for handle: ObjectHandle, in rect: CGRect) -> CGPoint? {
        switch handle {
        case .topLeft:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        case .topRight:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomLeft:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomRight:
            return CGPoint(x: rect.minX, y: rect.minY)
        default:
            return nil
        }
    }

    /// Constrains a shape drag to a square when ⇧ is held, growing from
    /// the drag start corner.
    public static func constrainDrag(start: CGPoint, current: CGPoint, square: Bool) -> CGRect {
        var rect = CGRect(
            x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(current.x - start.x), height: abs(current.y - start.y))
        if square {
            let side = max(rect.width, rect.height)
            rect.size = CGSize(width: side, height: side)
            if current.x < start.x {
                rect.origin.x = start.x - side
            }
            if current.y < start.y {
                rect.origin.y = start.y - side
            }
        }
        return rect
    }

    /// Constrains a line/arrow drag to horizontal/vertical/45° when ⇧
    /// is held.
    public static func constrainLine(start: CGPoint, current: CGPoint, axis: Bool) -> CGPoint {
        guard axis else {
            return current
        }
        let delta = CGVector(dx: current.x - start.x, dy: current.y - start.y)
        let angle = atan2(delta.dy, delta.dx)
        let step = Double.pi / 4
        let snapped = (angle / step).rounded() * step
        let length = (delta.dx * delta.dx + delta.dy * delta.dy).squareRoot()
        return CGPoint(x: start.x + cos(snapped) * length, y: start.y + sin(snapped) * length)
    }
}
