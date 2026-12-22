import AppKit
import OCAnnotation
import SwiftUI

/// Selection-aware inspector bindings. The model and engine remain the
/// only document writers; controls never directly replace object payloads.
@MainActor
struct EditorInspectorBindings {
    let model: EditorModel
    private var object: AnnotationObject? { model.inspectedObject }

    var color: Binding<Color> {
        Binding(
            get: {
                let color = colorValue
                return Color(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
            },
            set: { value in
                guard let resolved = NSColor(value).usingColorSpace(.sRGB) else { return }
                let coalesce = model.prepareColorCoalescing(key: "style-color")
                model.applyStyleChanges(
                    [
                        .color(
                            AnnotationColor(
                                red: resolved.redComponent, green: resolved.greenComponent,
                                blue: resolved.blueComponent, alpha: resolved.alphaComponent))
                    ],
                    explicitCoalesceKey: coalesce)
            })
    }

    private var colorValue: AnnotationColor {
        switch object {
        case .arrow(_, let payload)?: payload.color
        case .line(_, let payload)?: payload.color
        case .shape(_, let payload)?: payload.color
        case .pencil(_, let payload)?: payload.color
        case .text(_, let payload)?: payload.color
        case .counter(_, let payload)?: payload.color
        case .highlighter(_, let payload)?: payload.color
        case .obscure(_, let payload)?: payload.fill
        default: model.strokeColor
        }
    }

    var strokeWidth: Binding<Double> {
        Binding(
            get: {
                switch object {
                case .arrow(_, let payload)?: payload.lineWidth
                case .line(_, let payload)?: payload.lineWidth
                case .shape(_, let payload)?: payload.lineWidth
                case .pencil(_, let payload)?: payload.lineWidth
                default: model.lineWidth
                }
            }, set: { model.applyStyleChange(.strokeWidth($0)) })
    }

    var fontSize: Binding<Double> {
        Binding(
            get: {
                if case .text(_, let payload)? = object { return payload.fontSize }
                if case .counter(_, let payload)? = object {
                    let spec = AnnotationDefaults.counterSpec(payload.style)
                    return payload.diameter * spec.fontSize / spec.diameter
                }
                return model.fontSize
            }, set: { model.applyStyleChange(.fontSize($0)) })
    }

    var arrowStyle: Binding<ArrowStyleID> {
        Binding(
            get: {
                if case .arrow(_, let payload)? = object { return payload.style }
                return model.arrowStyle
            }, set: { model.applyStyleChange(.arrowStyle($0)) })
    }

    var arrowHead: Binding<ArrowHead> {
        Binding(
            get: {
                if case .arrow(_, let payload)? = object { return payload.head }
                return model.arrowHeadOverride ?? AnnotationDefaults.arrowSpec(model.arrowStyle).defaultHead
            }, set: { model.applyStyleChange(.arrowHead($0)) })
    }

    var textStyle: Binding<TextStyleID> {
        Binding(
            get: {
                if case .text(_, let payload)? = object { return payload.style }
                return model.textStyle
            }, set: { model.applyStyleChange(.textStyle($0)) })
    }

    var counterStyle: Binding<CounterStyleID> {
        Binding(
            get: {
                if case .counter(_, let payload)? = object { return payload.style }
                return model.counterStyle
            }, set: { model.applyStyleChange(.counterStyle($0)) })
    }

    var spotlightDim: Binding<Double> {
        Binding(
            get: {
                if case .spotlight(_, let payload)? = object { return payload.dimAlpha }
                return model.spotlightDim
            }, set: { model.applyStyleChange(.spotlightDim($0)) })
    }

    var intensity: Binding<Double> {
        Binding(
            get: {
                if case .obscure(_, let payload)? = object { return payload.intensity }
                return model.obscureIntensity
            }, set: { model.applyStyleChange(.obscureIntensity($0)) })
    }

    var imageCornerRadius: Binding<Double> {
        Binding(
            get: {
                if case .image(_, let payload)? = object { return payload.cornerRadius }
                return 0
            }, set: { model.applyStyleChange(.imageCornerRadius($0)) })
    }

    var imageOpacity: Binding<Double> {
        Binding(
            get: {
                if case .image(_, let payload)? = object { return payload.opacity }
                return 1
            }, set: { model.applyStyleChange(.imageOpacity($0)) })
    }

    var imageLockAspectRatio: Binding<Bool> {
        Binding(
            get: {
                if case .image(_, let payload)? = object { return payload.lockAspectRatio }
                return true
            }, set: { model.applyStyleChange(.imageLockAspectRatio($0)) })
    }

    var curve: Binding<Double> {
        Binding(
            get: {
                guard case .arrow(_, let payload)? = object, let control = payload.control else {
                    return AnnotationDefaults.defaultArrowCurveOffset
                }
                let deltaX = payload.end.x - payload.start.x
                let deltaY = payload.end.y - payload.start.y
                let squared = deltaX * deltaX + deltaY * deltaY
                guard squared > 0 else { return AnnotationDefaults.defaultArrowCurveOffset }
                let offsetX = control.x - (payload.start.x + payload.end.x) / 2
                let offsetY = control.y - (payload.start.y + payload.end.y) / 2
                return min(max((-deltaY * offsetX + deltaX * offsetY) / squared, -1), 1)
            }, set: { model.applyStyleChange(.arrowCurve($0)) })
    }

    static func title(for head: ArrowHead) -> String {
        switch head {
        case .start: EditorStrings.arrowHeadStart
        case .end: EditorStrings.arrowHeadEnd
        case .both: EditorStrings.arrowHeadBoth
        }
    }
}
