import CoreGraphics
import Foundation

/// Style mutations shared by the inspector, palette, presets, and keyboard
/// shortcuts. Unsupported object families remain unchanged (ANN-02…09/15).
public enum AnnotationStyleChange: Sendable {
    case color(AnnotationColor)
    case strokeWidth(Double)
    case fontSize(Double)
    case arrowStyle(ArrowStyleID)
    case arrowHead(ArrowHead)
    case arrowCurve(Double)
    case textStyle(TextStyleID)
    case counterStyle(CounterStyleID)
    case spotlightDim(Double)
    case obscureIntensity(Double)
    case imageCornerRadius(Double)
    case imageOpacity(Double)
    case imageLockAspectRatio(Bool)

    public var fieldKey: String {
        switch self {
        case .color: "color"
        case .strokeWidth: "stroke-width"
        case .fontSize: "font-size"
        case .arrowStyle: "arrow-style"
        case .arrowHead: "arrow-head"
        case .arrowCurve: "arrow-curve"
        case .textStyle: "text-style"
        case .counterStyle: "counter-style"
        case .spotlightDim: "spotlight-dim"
        case .obscureIntensity: "obscure-intensity"
        case .imageCornerRadius: "image-corner-radius"
        case .imageOpacity: "image-opacity"
        case .imageLockAspectRatio: "image-lock-aspect"
        }
    }
}

public enum AnnotationRestyling {
    public static func apply(_ change: AnnotationStyleChange, to object: AnnotationObject) -> AnnotationObject {
        switch object {
        case .arrow(let id, let payload): return .arrow(id: id, object: arrow(payload, change))
        case .line, .shape, .pencil: return stroke(object, change)
        case .text(let id, let payload): return .text(id: id, object: text(payload, change))
        case .counter(let id, let payload): return .counter(id: id, object: counter(payload, change))
        case .highlighter, .spotlight, .obscure, .image: return overlay(object, change)
        default: return object
        }
    }

    private static func overlay(_ object: AnnotationObject, _ change: AnnotationStyleChange) -> AnnotationObject {
        switch object {
        case .highlighter(let id, var payload):
            if case .color(let color) = change {
                payload.color = AnnotationColor(red: color.red, green: color.green, blue: color.blue, alpha: 0.45)
            }
            return .highlighter(id: id, object: payload)
        case .spotlight(let id, var payload):
            if case .spotlightDim(let value) = change, value.isFinite { payload.dimAlpha = min(max(value, 0), 1) }
            return .spotlight(id: id, object: payload)
        case .obscure(let id, var payload):
            if case .obscureIntensity(let value) = change, value.isFinite { payload.intensity = max(value, 0) }
            if case .color(let color) = change, payload.effect == .opaqueFill {
                payload.fill = AnnotationColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
            }
            return .obscure(id: id, object: payload)
        case .image(let id, var payload):
            switch change {
            case .imageCornerRadius(let value) where value.isFinite:
                payload.cornerRadius = max(value, 0)
            case .imageOpacity(let value) where value.isFinite:
                payload.opacity = min(max(value, 0), 1)
            case .imageLockAspectRatio(let locked):
                payload.lockAspectRatio = locked
            default:
                break
            }
            return .image(id: id, object: payload)
        default: return object
        }
    }

    private static func arrow(_ original: ArrowObject, _ change: AnnotationStyleChange) -> ArrowObject {
        var payload = original
        switch change {
        case .color(let color): payload.color = color
        case .strokeWidth(let width): payload.lineWidth = positive(width, fallback: payload.lineWidth)
        case .arrowStyle(let style):
            payload.style = style
            payload.head = AnnotationDefaults.arrowSpec(style).defaultHead
        case .arrowHead(let head): payload.head = head
        case .arrowCurve(let offset):
            if offset.isFinite, payload.style == .curved {
                let start = payload.start.cgPoint
                let end = payload.end.cgPoint
                payload.control = CodablePoint(
                    CGPoint(
                        x: (start.x + end.x) / 2 - (end.y - start.y) * offset,
                        y: (start.y + end.y) / 2 + (end.x - start.x) * offset))
            }
        default: break
        }
        return payload
    }

    private static func stroke(_ object: AnnotationObject, _ change: AnnotationStyleChange) -> AnnotationObject {
        switch object {
        case .line(let id, var payload):
            if case .color(let color) = change { payload.color = color }
            if case .strokeWidth(let width) = change {
                payload.lineWidth = positive(width, fallback: payload.lineWidth)
            }
            return .line(id: id, object: payload)
        case .shape(let id, var payload):
            if case .color(let color) = change { payload.color = color }
            if case .strokeWidth(let width) = change {
                payload.lineWidth = positive(width, fallback: payload.lineWidth)
            }
            return .shape(id: id, object: payload)
        case .pencil(let id, var payload):
            if case .color(let color) = change { payload.color = color }
            if case .strokeWidth(let width) = change {
                payload.lineWidth = positive(width, fallback: payload.lineWidth)
            }
            return .pencil(id: id, object: payload)
        default: return object
        }
    }

    private static func text(_ original: TextObject, _ change: AnnotationStyleChange) -> TextObject {
        var payload = original
        switch change {
        case .color(let color): payload.color = color
        case .fontSize(let size):
            payload.fontSize = positive(size, fallback: payload.fontSize)
            payload.frame = fittedFrame(for: payload)
        case .textStyle(let style):
            let previousStyle = payload.style
            payload.style = style
            payload.fontSize = AnnotationDefaults.textSpec(style).fontSize
            if style == .marker {
                payload.color = .white
            } else if previousStyle == .marker, payload.color == .white {
                payload.color = AnnotationDefaults.textSpec(style).color
            }
            payload.frame = fittedFrame(for: payload)
        default: break
        }
        return payload
    }

    private static func fittedFrame(for text: TextObject) -> CodableRect {
        let fitted = AnnotationDefaults.fittedTextSize(
            for: text.text, style: text.style, fontSize: text.fontSize,
            minWidth: 48, minHeight: max(text.fontSize * 1.4, 28),
            constrainedToWidth: max(text.frame.width, 160))
        return CodableRect(
            x: text.frame.x, y: text.frame.y,
            width: max(text.frame.width, Double(fitted.width)),
            height: Double(fitted.height))
    }

    private static func counter(_ original: CounterObject, _ change: AnnotationStyleChange) -> CounterObject {
        var payload = original
        switch change {
        case .color(let color): payload.color = color
        case .counterStyle(let style): payload.style = style
        case .fontSize(let size):
            let spec = AnnotationDefaults.counterSpec(payload.style)
            if size.isFinite, size > 0 { payload.diameter = size * spec.diameter / spec.fontSize }
        default: break
        }
        return payload
    }

    private static func positive(_ value: Double, fallback: Double) -> Double {
        value.isFinite && value > 0 ? value : fallback
    }
}
