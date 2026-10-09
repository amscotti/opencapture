import CoreGraphics
import Foundation

/// Pure object-geometry transforms. Every document-wide transform
/// (resize, rotate, flip, crop-shift) routes through these functions so
/// object math is identical in commands, the renderer, and tests.
///
/// All coordinates are top-left-origin base pixels.
public enum ObjectTransforms {
    // MARK: - Points and rects

    public static func scale(_ point: CGPoint, by factor: CGFloat) -> CGPoint {
        CGPoint(x: point.x * factor, y: point.y * factor)
    }

    public static func scale(_ rect: CGRect, by factor: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x * factor, y: rect.origin.y * factor,
            width: rect.size.width * factor, height: rect.size.height * factor)
    }

    public static func shift(_ point: CGPoint, by delta: CGVector) -> CGPoint {
        CGPoint(x: point.x + delta.dx, y: point.y + delta.dy)
    }

    public static func shift(_ rect: CGRect, by delta: CGVector) -> CGRect {
        rect.offsetBy(dx: delta.dx, dy: delta.dy)
    }

    /// 90° clockwise rotation of a point inside `size` (top-left origin).
    public static func rotate90CW(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: size.height - point.y, y: point.x)
    }

    /// 90° clockwise rotation of a rect inside `size`. The result stays
    /// normalized (non-negative dimensions).
    public static func rotate90CW(_ rect: CGRect, in size: CGSize) -> CGRect {
        let rotated = CGRect(
            x: size.height - rect.maxY, y: rect.minX,
            width: rect.height, height: rect.width)
        return rotated.standardized
    }

    /// Counterclockwise rotation, for revert paths and tests.
    public static func rotate90CCW(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.y, y: size.width - point.x)
    }

    public static func rotate90CCW(_ rect: CGRect, in size: CGSize) -> CGRect {
        let rotated = CGRect(
            x: rect.minY, y: size.width - rect.maxX,
            width: rect.height, height: rect.width)
        return rotated.standardized
    }

    public static func flipHorizontal(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: size.width - point.x, y: point.y)
    }

    public static func flipHorizontal(_ rect: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: size.width - rect.maxX, y: rect.minY,
            width: rect.width, height: rect.height
        ).standardized
    }

    public static func flipVertical(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x, y: size.height - point.y)
    }

    public static func flipVertical(_ rect: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: rect.minX, y: size.height - rect.maxY,
            width: rect.width, height: rect.height
        ).standardized
    }

    // MARK: - Objects

    /// Scales an object's geometry and size-like attributes (stroke,
    /// font, intensity) by `factor`. The single resize policy: geometry
    /// and every size-like attribute scale together.
    public static func scale(_ object: AnnotationObject, by factor: Double) -> AnnotationObject {
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            return scaleStroke(object, by: factor)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            return scalePlaced(object, by: factor)
        }
    }

    /// Shifts an object's geometry by `delta` (crop-origin moves).
    public static func shift(_ object: AnnotationObject, by delta: CGVector) -> AnnotationObject {
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            return shiftStroke(object, by: delta)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            return shiftPlaced(object, by: delta)
        }
    }

    /// Document orientation. Exactly one of these applies per command.
    public enum Orientation: Sendable {
        case rotate90CW
        case rotate90CCW
        case flipHorizontal
        case flipVertical
    }

    /// Reorients an object's geometry inside a base of `size`.
    public static func reorient(_ object: AnnotationObject, _ orientation: Orientation, in size: CGSize)
        -> AnnotationObject
    {
        func point(_ point: CGPoint) -> CGPoint {
            switch orientation {
            case .rotate90CW: return rotate90CW(point, in: size)
            case .rotate90CCW: return rotate90CCW(point, in: size)
            case .flipHorizontal: return flipHorizontal(point, in: size)
            case .flipVertical: return flipVertical(point, in: size)
            }
        }
        func rect(_ rect: CGRect) -> CGRect {
            switch orientation {
            case .rotate90CW: return rotate90CW(rect, in: size)
            case .rotate90CCW: return rotate90CCW(rect, in: size)
            case .flipHorizontal: return flipHorizontal(rect, in: size)
            case .flipVertical: return flipVertical(rect, in: size)
            }
        }
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            return reorientStroke(object, point: point, rect: rect)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            return reorientPlaced(object, point: point, rect: rect)
        }
    }

}

/// Pencil auto-smoothing: Chaikin corner-cutting, applied at stroke
/// commit so stored points are already smooth and deterministic.
public enum PencilSmoothing {
    public static func smooth(_ points: [CGPoint], passes: Int = AnnotationDefaults.pencilSmoothingPasses) -> [CGPoint]
    {
        guard points.count > 2, passes > 0 else {
            return points
        }
        var current = points
        for _ in 0..<passes {
            current = chaikin(current)
        }
        return current
    }

    private static func chaikin(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else {
            return points
        }
        var output: [CGPoint] = [points[0]]
        for index in 0..<(points.count - 1) {
            let first = points[index]
            let second = points[index + 1]
            output.append(
                CGPoint(
                    x: 0.75 * first.x + 0.25 * second.x,
                    y: 0.75 * first.y + 0.25 * second.y))
            output.append(
                CGPoint(
                    x: 0.25 * first.x + 0.75 * second.x,
                    y: 0.25 * first.y + 0.75 * second.y))
        }
        output.append(points[points.count - 1])
        return output
    }
}
