import Foundation
import OCAnnotation
import OCBackground

/// Localized display titles for annotation styles. Views never render
/// raw style IDs; these tables resolve catalog entries instead.
/// Tests pin total coverage of every style.
enum ArrowStyleTitles {
    static func title(for style: ArrowStyleID) -> String {
        switch style {
        case .straight: return EditorStrings.styleArrowStraight
        case .doubleHeaded: return EditorStrings.styleArrowDoubleHeaded
        case .curved: return EditorStrings.styleArrowCurved
        case .elbow: return EditorStrings.styleArrowElbow
        }
    }
}

/// Localized display titles for text styles.
enum TextStyleTitles {
    static func title(for style: TextStyleID) -> String {
        switch style {
        case .title: return EditorStrings.styleTextTitle
        case .heading: return EditorStrings.styleTextHeading
        case .body: return EditorStrings.styleTextBody
        case .caption: return EditorStrings.styleTextCaption
        case .quote: return EditorStrings.styleTextQuote
        case .code: return EditorStrings.styleTextCode
        case .marker: return EditorStrings.styleTextMarker
        }
    }
}

/// Localized display titles for counter styles.
enum CounterStyleTitles {
    static func title(for style: CounterStyleID) -> String {
        switch style {
        case .filledCircle: return EditorStrings.styleCounterFilledCircle
        case .ring: return EditorStrings.styleCounterRing
        case .roundedSquare: return EditorStrings.styleCounterRoundedSquare
        }
    }
}

/// Localized titles for the 3×3 background alignment grid.
enum AlignmentTitles {
    static func title(for alignment: BackgroundAlignment) -> String {
        switch alignment {
        case .topLeft: return EditorStrings.backgroundAlignTopLeft
        case .topCenter: return EditorStrings.backgroundAlignTopCenter
        case .topRight: return EditorStrings.backgroundAlignTopRight
        case .middleLeft: return EditorStrings.backgroundAlignMiddleLeft
        case .center: return EditorStrings.backgroundAlignCenter
        case .middleRight: return EditorStrings.backgroundAlignMiddleRight
        case .bottomLeft: return EditorStrings.backgroundAlignBottomLeft
        case .bottomCenter: return EditorStrings.backgroundAlignBottomCenter
        case .bottomRight: return EditorStrings.backgroundAlignBottomRight
        }
    }
}

/// Localized background design names. Unknown future designs fall back
/// to the engine name so a library addition never renders blank.
enum DesignTitles {
    static func title(id: String, fallback: String) -> String {
        let key = "editor.background.design.\(id)"
        let value = EditorStrings.text(key)
        return value == key ? fallback : value
    }

    static func title(for design: BackgroundDesign) -> String {
        title(id: design.id, fallback: design.name)
    }
}

/// Localized object-kind names for assistive-tech labels.
enum ObjectKindTitles {
    static func title(for object: AnnotationObject) -> String {
        if let stroke = strokeTitle(for: object) {
            return stroke
        }
        return placedTitle(for: object)
    }

    private static func strokeTitle(for object: AnnotationObject) -> String? {
        switch object {
        case .arrow: return EditorStrings.objectArrow
        case .line: return EditorStrings.objectLine
        case .shape: return EditorStrings.objectShape
        case .pencil: return EditorStrings.objectPencil
        case .highlighter: return EditorStrings.objectHighlighter
        default: return nil
        }
    }

    private static func placedTitle(for object: AnnotationObject) -> String {
        switch object {
        case .text: return EditorStrings.objectText
        case .counter: return EditorStrings.objectCounter
        case .spotlight: return EditorStrings.objectSpotlight
        case .obscure: return EditorStrings.objectObscure
        case .image: return EditorStrings.objectImage
        default: return EditorStrings.objectUnknown
        }
    }
}
