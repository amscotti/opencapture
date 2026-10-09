import CoreGraphics
import Foundation

/// Pure object-geometry transforms. Every document-wide transform

/// Per-family object routing for the geometry transforms.
extension ObjectTransforms {
    static func scaleStroke(_ object: AnnotationObject, by factor: Double) -> AnnotationObject {
        let scalar = CGFloat(factor)
        switch object {
        case .arrow(let id, var payload):
            payload.start = CodablePoint(scale(payload.start.cgPoint, by: scalar))
            payload.end = CodablePoint(scale(payload.end.cgPoint, by: scalar))
            payload.control = payload.control.map { CodablePoint(scale($0.cgPoint, by: scalar)) }
            payload.lineWidth *= factor
            return .arrow(id: id, object: payload)
        case .line(let id, var payload):
            payload.start = CodablePoint(scale(payload.start.cgPoint, by: scalar))
            payload.end = CodablePoint(scale(payload.end.cgPoint, by: scalar))
            payload.lineWidth *= factor
            return .line(id: id, object: payload)
        case .shape(let id, var payload):
            payload.rect = CodableRect(scale(payload.rect.cgRect, by: scalar))
            payload.lineWidth *= factor
            return .shape(id: id, object: payload)
        case .pencil(let id, var payload):
            payload.points = payload.points.map { CodablePoint(scale($0.cgPoint, by: scalar)) }
            payload.lineWidth *= factor
            return .pencil(id: id, object: payload)
        case .highlighter(let id, var payload):
            payload.rect = CodableRect(scale(payload.rect.cgRect, by: scalar))
            return .highlighter(id: id, object: payload)
        default:
            fatalError("unreachable: scale routes only stroke objects here")
        }
    }

    static func scalePlaced(_ object: AnnotationObject, by factor: Double) -> AnnotationObject {
        let scalar = CGFloat(factor)
        switch object {
        case .text(let id, var payload):
            payload.frame = CodableRect(scale(payload.frame.cgRect, by: scalar))
            payload.fontSize *= factor
            return .text(id: id, object: payload)
        case .counter(let id, var payload):
            payload.center = CodablePoint(scale(payload.center.cgPoint, by: scalar))
            payload.diameter *= factor
            return .counter(id: id, object: payload)
        case .spotlight(let id, var payload):
            payload.rect = CodableRect(scale(payload.rect.cgRect, by: scalar))
            payload.cornerRadius *= factor
            return .spotlight(id: id, object: payload)
        case .obscure(let id, var payload):
            payload.rect = CodableRect(scale(payload.rect.cgRect, by: scalar))
            payload.intensity *= factor
            return .obscure(id: id, object: payload)
        case .image(let id, var payload):
            payload.rect = CodableRect(scale(payload.rect.cgRect, by: scalar))
            payload.cornerRadius *= factor
            return .image(id: id, object: payload)
        case .unknown:
            return object
        default:
            fatalError("unreachable: scale routes only placed objects here")
        }
    }

    static func shiftStroke(_ object: AnnotationObject, by delta: CGVector) -> AnnotationObject {
        switch object {
        case .arrow(let id, var payload):
            payload.start = CodablePoint(shift(payload.start.cgPoint, by: delta))
            payload.end = CodablePoint(shift(payload.end.cgPoint, by: delta))
            payload.control = payload.control.map { CodablePoint(shift($0.cgPoint, by: delta)) }
            return .arrow(id: id, object: payload)
        case .line(let id, var payload):
            payload.start = CodablePoint(shift(payload.start.cgPoint, by: delta))
            payload.end = CodablePoint(shift(payload.end.cgPoint, by: delta))
            return .line(id: id, object: payload)
        case .shape(let id, var payload):
            payload.rect = CodableRect(shift(payload.rect.cgRect, by: delta))
            return .shape(id: id, object: payload)
        case .pencil(let id, var payload):
            payload.points = payload.points.map { CodablePoint(shift($0.cgPoint, by: delta)) }
            return .pencil(id: id, object: payload)
        case .highlighter(let id, var payload):
            payload.rect = CodableRect(shift(payload.rect.cgRect, by: delta))
            return .highlighter(id: id, object: payload)
        default:
            fatalError("unreachable: shift routes only stroke objects here")
        }
    }

    static func shiftPlaced(_ object: AnnotationObject, by delta: CGVector) -> AnnotationObject {
        switch object {
        case .text(let id, var payload):
            payload.frame = CodableRect(shift(payload.frame.cgRect, by: delta))
            return .text(id: id, object: payload)
        case .counter(let id, var payload):
            payload.center = CodablePoint(shift(payload.center.cgPoint, by: delta))
            return .counter(id: id, object: payload)
        case .spotlight(let id, var payload):
            payload.rect = CodableRect(shift(payload.rect.cgRect, by: delta))
            return .spotlight(id: id, object: payload)
        case .obscure(let id, var payload):
            payload.rect = CodableRect(shift(payload.rect.cgRect, by: delta))
            return .obscure(id: id, object: payload)
        case .image(let id, var payload):
            payload.rect = CodableRect(shift(payload.rect.cgRect, by: delta))
            return .image(id: id, object: payload)
        case .unknown:
            return object
        default:
            fatalError("unreachable: shift routes only placed objects here")
        }
    }

    static func reorientStroke(
        _ object: AnnotationObject, point: (CGPoint) -> CGPoint, rect: (CGRect) -> CGRect
    ) -> AnnotationObject {
        switch object {
        case .arrow(let id, var payload):
            payload.start = CodablePoint(point(payload.start.cgPoint))
            payload.end = CodablePoint(point(payload.end.cgPoint))
            payload.control = payload.control.map { CodablePoint(point($0.cgPoint)) }
            return .arrow(id: id, object: payload)
        case .line(let id, var payload):
            payload.start = CodablePoint(point(payload.start.cgPoint))
            payload.end = CodablePoint(point(payload.end.cgPoint))
            return .line(id: id, object: payload)
        case .shape(let id, var payload):
            payload.rect = CodableRect(rect(payload.rect.cgRect))
            return .shape(id: id, object: payload)
        case .pencil(let id, var payload):
            payload.points = payload.points.map { CodablePoint(point($0.cgPoint)) }
            return .pencil(id: id, object: payload)
        case .highlighter(let id, var payload):
            payload.rect = CodableRect(rect(payload.rect.cgRect))
            return .highlighter(id: id, object: payload)
        default:
            fatalError("unreachable: reorient routes only stroke objects here")
        }
    }

    static func reorientPlaced(
        _ object: AnnotationObject, point: (CGPoint) -> CGPoint, rect: (CGRect) -> CGRect
    ) -> AnnotationObject {
        switch object {
        case .text(let id, var payload):
            payload.frame = CodableRect(rect(payload.frame.cgRect))
            return .text(id: id, object: payload)
        case .counter(let id, var payload):
            payload.center = CodablePoint(point(payload.center.cgPoint))
            return .counter(id: id, object: payload)
        case .spotlight(let id, var payload):
            payload.rect = CodableRect(rect(payload.rect.cgRect))
            return .spotlight(id: id, object: payload)
        case .obscure(let id, var payload):
            payload.rect = CodableRect(rect(payload.rect.cgRect))
            return .obscure(id: id, object: payload)
        case .image(let id, var payload):
            payload.rect = CodableRect(rect(payload.rect.cgRect))
            return .image(id: id, object: payload)
        case .unknown:
            return object
        default:
            fatalError("unreachable: reorient routes only placed objects here")
        }
    }
}
