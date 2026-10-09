import CoreGraphics
import CoreText
import Foundation

/// Stroke-object drawing for the annotation renderer (arrows,
/// lines, shapes, pencil, highlighter).
extension ObjectDrawer {
    mutating func drawStroke(_ object: AnnotationObject) {
        switch object {
        case .arrow(_, let payload):
            drawArrow(payload)
        case .line(_, let payload):
            drawLine(payload)
        case .shape(_, let payload):
            drawShape(payload)
        case .pencil(_, let payload):
            drawPencil(payload)
        case .highlighter(_, let payload):
            drawHighlighter(payload)
        default:
            fatalError("unreachable: draw routes only stroke objects here")
        }
    }

    // MARK: Shapes

    mutating func drawArrow(_ arrow: ArrowObject) {
        guard let stroke = color(arrow.color) else {
            return
        }
        let start = mapping.point(arrow.start.cgPoint)
        let end = mapping.point(arrow.end.cgPoint)
        let path = CGMutablePath()
        switch arrow.style {
        case .straight, .doubleHeaded:
            path.move(to: start)
            path.addLine(to: end)
        case .curved:
            // The shared default-bow definition keeps painted bounds
            // and rendered pixels on the same geometry.
            let controlPoint =
                arrow.control.map { $0.cgPoint }
                ?? ArrowHeadGeometry.defaultControl(start: arrow.start.cgPoint, end: arrow.end.cgPoint)
            let control = mapping.point(controlPoint)
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
        case .elbow:
            path.move(to: start)
            path.addLine(to: CGPoint(x: end.x, y: start.y))
            path.addLine(to: end)
        }
        context.saveGState()
        for polygon in ArrowHeadGeometry.shaftClips(for: arrow, extent: mapping.extent) {
            let clip = CGMutablePath()
            clip.addLines(between: polygon.map { mapping.point($0) })
            clip.closeSubpath()
            context.addPath(clip)
            context.clip()
        }
        context.addPath(path)
        context.setStrokeColor(stroke)
        context.setLineWidth(CGFloat(arrow.lineWidth))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
        for polygon in ArrowHeadGeometry.polygons(for: arrow) {
            drawHead(polygon.map { mapping.point($0) }, color: stroke)
        }
    }

    private func drawHead(_ points: [CGPoint], color: CGColor) {
        guard points.count == 3 else { return }
        context.saveGState()
        context.beginPath()
        context.move(to: points[0])
        context.addLine(to: points[1])
        context.addLine(to: points[2])
        context.closePath()
        context.setFillColor(color)
        context.fillPath()
        context.restoreGState()
    }

    func drawLine(_ line: LineObject) {
        guard let stroke = color(line.color) else {
            return
        }
        context.saveGState()
        context.move(to: mapping.point(line.start.cgPoint))
        context.addLine(to: mapping.point(line.end.cgPoint))
        context.setStrokeColor(stroke)
        context.setLineWidth(CGFloat(line.lineWidth))
        context.setLineCap(.round)
        context.strokePath()
        context.restoreGState()
    }

    func drawShape(_ shape: ShapeObject) {
        guard let paint = color(shape.color) else {
            return
        }
        let rect = mapping.rect(shape.rect.cgRect)
        context.saveGState()
        switch shape.kind {
        case .rectangle:
            context.setStrokeColor(paint)
            context.setLineWidth(CGFloat(shape.lineWidth))
            context.stroke(rect)
        case .filledRectangle:
            context.setFillColor(paint)
            context.fill(rect)
        case .ellipse:
            context.setStrokeColor(paint)
            context.setLineWidth(CGFloat(shape.lineWidth))
            context.strokeEllipse(in: rect)
        }
        context.restoreGState()
    }

    func drawPencil(_ pencil: PencilObject) {
        guard pencil.points.count >= 2, let stroke = color(pencil.color) else {
            return
        }
        context.saveGState()
        let path = CGMutablePath()
        path.move(to: mapping.point(pencil.points[0].cgPoint))
        for point in pencil.points.dropFirst() {
            path.addLine(to: mapping.point(point.cgPoint))
        }
        context.addPath(path)
        context.setStrokeColor(stroke)
        context.setLineWidth(CGFloat(pencil.lineWidth))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }

    func drawHighlighter(_ marker: HighlighterObject) {
        guard let fill = color(marker.color) else {
            return
        }
        let rect = mapping.rect(marker.rect.cgRect)
        context.saveGState()
        let path = CGPath(
            roundedRect: rect, cornerWidth: min(rect.height / 2, 8),
            cornerHeight: min(rect.height / 2, 8), transform: nil)
        context.addPath(path)
        context.setFillColor(fill)
        context.fillPath()
        context.restoreGState()
    }

}
