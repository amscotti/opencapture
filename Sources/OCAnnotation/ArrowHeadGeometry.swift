import CoreGraphics
import Foundation

/// Head polygons in document coordinates. Rendering and painted bounds
/// share these points so thick heads cannot be clipped at the image edge.
enum ArrowHeadGeometry {
    /// Default bow for the curved style without an explicit control:
    /// 20% of the chord, perpendicular to it. The renderer and the
    /// painted-bounds math must agree on this point.
    static func defaultControl(start: CGPoint, end: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let delta = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let length = max((delta.dx * delta.dx + delta.dy * delta.dy).squareRoot(), 1)
        return CGPoint(
            x: mid.x - delta.dy / length * length * AnnotationDefaults.defaultArrowCurveOffset,
            y: mid.y + delta.dx / length * length * AnnotationDefaults.defaultArrowCurveOffset)
    }

    static func polygons(for arrow: ArrowObject) -> [[CGPoint]] {
        let start = arrow.start.cgPoint
        let end = arrow.end.cgPoint
        let delta = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let endDirection: CGVector
        let startDirection: CGVector
        switch arrow.style {
        case .curved:
            // Head orientation follows the path tangent at each tip,
            // not the chord: the quad curve leaves/enters along the
            // control point.
            let control = arrow.control.map { $0.cgPoint } ?? defaultControl(start: start, end: end)
            endDirection = CGVector(dx: end.x - control.x, dy: end.y - control.y)
            startDirection = CGVector(dx: control.x - start.x, dy: control.y - start.y)
        case .elbow:
            endDirection = end.y == start.y ? delta : CGVector(dx: 0, dy: end.y - start.y)
            startDirection =
                start.x == end.x
                ? CGVector(dx: -delta.dx, dy: -delta.dy) : CGVector(dx: start.x - end.x, dy: 0)
        case .straight, .doubleHeaded:
            endDirection = delta
            startDirection = CGVector(dx: -delta.dx, dy: -delta.dy)
        }
        let ends: [(CGPoint, CGVector)]
        switch arrow.head {
        case .end: ends = [(end, endDirection)]
        case .start: ends = [(start, startDirection)]
        case .both: ends = [(end, endDirection), (start, startDirection)]
        }
        let spec = AnnotationDefaults.arrowSpec(arrow.style)
        return ends.map { triangle(tip: $0.0, direction: $0.1, spec: spec, width: arrow.lineWidth) }
    }

    static func paintedBounds(for arrow: ArrowObject) -> CGRect? {
        var pathPoints = [arrow.start.cgPoint, arrow.end.cgPoint]
        if arrow.style == .curved {
            // The default bow draws outside the chord; bounds must
            // include it or selection/hit-testing miss the bulge.
            pathPoints.append(
                arrow.control.map { $0.cgPoint }
                    ?? defaultControl(start: arrow.start.cgPoint, end: arrow.end.cgPoint))
        }
        guard var bounds = Rects.bounding(pathPoints)?.insetBy(dx: -arrow.lineWidth, dy: -arrow.lineWidth) else {
            return nil
        }
        for polygon in polygons(for: arrow) {
            if let head = Rects.bounding(polygon) { bounds = bounds.union(head) }
        }
        return bounds
    }

    /// Half-planes hide the shaft's rounded cap inside each head. Without
    /// this the cap protrudes past the pointed tip, especially when thick.
    static func shaftClips(for arrow: ArrowObject, extent: CGRect) -> [[CGPoint]] {
        let angle = AnnotationDefaults.arrowSpec(arrow.style).headHalfAngleDegrees * .pi / 180
        let cutback = CGFloat(arrow.lineWidth / (2 * tan(angle)))
        return polygons(for: arrow).map { polygon in
            let tip = polygon[0]
            let center = CGPoint(x: (polygon[1].x + polygon[2].x) / 2, y: (polygon[1].y + polygon[2].y) / 2)
            let length = max(hypot(tip.x - center.x, tip.y - center.y), 1)
            let direction = CGVector(dx: (tip.x - center.x) / length, dy: (tip.y - center.y) / length)
            let reach = (abs(tip.x - extent.midX) + abs(tip.y - extent.midY) + extent.width + extent.height) * 4 + 1
            let anchor = CGPoint(x: tip.x - direction.dx * cutback, y: tip.y - direction.dy * cutback)
            let left = CGPoint(x: anchor.x - direction.dy * reach, y: anchor.y + direction.dx * reach)
            let right = CGPoint(x: anchor.x + direction.dy * reach, y: anchor.y - direction.dx * reach)
            return [
                left, right,
                CGPoint(x: right.x - direction.dx * reach, y: right.y - direction.dy * reach),
                CGPoint(x: left.x - direction.dx * reach, y: left.y - direction.dy * reach),
            ]
        }
    }

    private static func triangle(
        tip: CGPoint, direction: CGVector, spec: AnnotationDefaults.ArrowSpec, width: Double
    ) -> [CGPoint] {
        let angle = CGFloat(spec.headHalfAngleDegrees) * .pi / 180
        let length = CGFloat(spec.scaledHeadLength(lineWidth: width))
        let base = atan2(direction.dy, direction.dx)
        return [
            tip,
            CGPoint(x: tip.x - length * cos(base - angle), y: tip.y - length * sin(base - angle)),
            CGPoint(x: tip.x - length * cos(base + angle), y: tip.y - length * sin(base + angle)),
        ]
    }
}
