import CoreGraphics
import CoreText
import Foundation

/// One authoritative defaults catalog for tool styles. Documents store
/// resolved values, so these defaults may evolve without rewriting
/// saved projects.
public enum AnnotationDefaults {
    // MARK: - Arrows

    /// Head geometry per arrow style: head length and half-angle.
    /// The curved style interpolates through `control`; elbow routes
    /// through right angles; heads render at `head` ends.
    public struct ArrowSpec: Sendable, Equatable {
        public let style: ArrowStyleID
        public let headLength: Double
        public let headHalfAngleDegrees: Double
        public let defaultLineWidth: Double
        public let defaultHead: ArrowHead

        public init(
            style: ArrowStyleID, headLength: Double, headHalfAngleDegrees: Double,
            defaultLineWidth: Double, defaultHead: ArrowHead
        ) {
            self.style = style
            self.headLength = headLength
            self.headHalfAngleDegrees = headHalfAngleDegrees
            self.defaultLineWidth = defaultLineWidth
            self.defaultHead = defaultHead
        }

        /// The reference head and cap allowance scale together with the
        /// stroke, preserving the style's proportions at every width.
        public func scaledHeadLength(lineWidth: Double) -> Double {
            guard lineWidth.isFinite, lineWidth > 0, defaultLineWidth > 0 else { return 0 }
            return (headLength + defaultLineWidth / 2) * lineWidth / defaultLineWidth
        }
    }

    public static let arrowSpecs: [ArrowStyleID: ArrowSpec] = [
        .straight: ArrowSpec(
            style: .straight, headLength: 18, headHalfAngleDegrees: 28,
            defaultLineWidth: 4, defaultHead: .end),
        .doubleHeaded: ArrowSpec(
            style: .doubleHeaded, headLength: 16, headHalfAngleDegrees: 28,
            defaultLineWidth: 4, defaultHead: .both),
        .curved: ArrowSpec(
            style: .curved, headLength: 18, headHalfAngleDegrees: 26,
            defaultLineWidth: 4, defaultHead: .end),
        .elbow: ArrowSpec(
            style: .elbow, headLength: 16, headHalfAngleDegrees: 28,
            defaultLineWidth: 4, defaultHead: .end),
    ]
    public static let defaultArrowCurveOffset = 0.2

    public static func arrowSpec(_ style: ArrowStyleID) -> ArrowSpec {
        // Every CaseIterable style has a row; a missing row is a
        // programmer error, and the straight fallback keeps rendering
        // total rather than crashing a document open.
        arrowSpecs[style] ?? arrowSpecs[.straight]
            ?? ArrowSpec(
                style: .straight, headLength: 18, headHalfAngleDegrees: 28,
                defaultLineWidth: 4, defaultHead: .end)
    }

    // MARK: - Text

    /// Original text style specifications.
    public struct TextSpec: Sendable, Equatable {
        public let style: TextStyleID
        public let fontSize: Double
        public let weight: TextWeight
        public let color: AnnotationColor
        public let italic: Bool

        public init(
            style: TextStyleID, fontSize: Double, weight: TextWeight, color: AnnotationColor, italic: Bool = false
        ) {
            self.style = style
            self.fontSize = fontSize
            self.weight = weight
            self.color = color
            self.italic = italic
        }
    }

    public enum TextWeight: String, Sendable, Equatable {
        case regular
        case medium
        case semibold
        case bold
    }

    public static let textSpecs: [TextStyleID: TextSpec] = [
        .title: TextSpec(style: .title, fontSize: 44, weight: .bold, color: .black),
        .heading: TextSpec(style: .heading, fontSize: 32, weight: .semibold, color: .black),
        .body: TextSpec(style: .body, fontSize: 24, weight: .regular, color: .black),
        .caption: TextSpec(
            style: .caption, fontSize: 18, weight: .regular, color: AnnotationColor(red: 0.35, green: 0.35, blue: 0.38)),
        .quote: TextSpec(
            style: .quote, fontSize: 24, weight: .regular, color: AnnotationColor(red: 0.25, green: 0.25, blue: 0.28),
            italic: true),
        .code: TextSpec(
            style: .code, fontSize: 20, weight: .medium, color: AnnotationColor(red: 0.15, green: 0.2, blue: 0.35)),
        .marker: TextSpec(style: .marker, fontSize: 28, weight: .bold, color: .white),
    ]

    public static func textSpec(_ style: TextStyleID) -> TextSpec {
        textSpecs[style] ?? TextSpec(style: .body, fontSize: 24, weight: .regular, color: .black)
    }

    /// Fixed families for deterministic text rendering. System-font
    /// substitution would drift with OS releases; these families ship
    /// on every supported OS.
    public static func fontName(for style: TextStyleID, weight: TextWeight, italic: Bool) -> String {
        if style == .code {
            return weight == .regular ? "Menlo-Regular" : "Menlo-Bold"
        }
        if italic {
            return "Helvetica-Oblique"
        }
        switch weight {
        case .regular: return "Helvetica"
        case .medium: return "Helvetica"
        case .semibold: return "Helvetica-Bold"
        case .bold: return "Helvetica-Bold"
        }
    }

    /// Computes a frame size that fits `text` under `style` and `fontSize`,
    /// wrapping at `maxWidth` when given.
    public static func fittedTextSize(
        for text: String, style: TextStyleID, fontSize: Double,
        minWidth: Double = 48, minHeight: Double = 28,
        constrainedToWidth maxWidth: Double? = nil
    ) -> CGSize {
        let spec = textSpec(style)
        let name = fontName(for: style, weight: spec.weight, italic: spec.italic)
        let size = CGFloat(max(fontSize, 1))
        let font = CTFontCreateWithName(name as CFString, size, nil)
        let sample = text.isEmpty ? " " : (text.hasSuffix("\n") ? text + " " : text)
        let styled = NSAttributedString(
            string: sample,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let framesetter = CTFramesetterCreateWithAttributedString(styled as CFAttributedString)
        let constraint = CGSize(
            width: maxWidth.map { CGFloat(max($0, minWidth)) } ?? CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRangeMake(0, 0), nil, constraint, nil)
        let horizontalPad: CGFloat = style == .marker ? 16 : 10
        let verticalPad: CGFloat = style == .marker ? 8 : 6
        return CGSize(
            width: max(ceil(suggested.width) + horizontalPad, CGFloat(minWidth)),
            height: max(ceil(suggested.height) + verticalPad, CGFloat(minHeight)))
    }

    // MARK: - Counters

    public struct CounterSpec: Sendable, Equatable {
        public let style: CounterStyleID
        public let diameter: Double
        public let fontSize: Double

        public init(style: CounterStyleID, diameter: Double, fontSize: Double) {
            self.style = style
            self.diameter = diameter
            self.fontSize = fontSize
        }
    }

    public static let counterSpecs: [CounterStyleID: CounterSpec] = [
        .filledCircle: CounterSpec(style: .filledCircle, diameter: 44, fontSize: 24),
        .ring: CounterSpec(style: .ring, diameter: 44, fontSize: 24),
        .roundedSquare: CounterSpec(style: .roundedSquare, diameter: 44, fontSize: 24),
    ]

    public static func counterSpec(_ style: CounterStyleID) -> CounterSpec {
        counterSpecs[style] ?? CounterSpec(style: .filledCircle, diameter: 44, fontSize: 24)
    }

    // MARK: - Brushes

    /// Manual highlighter brush height when no cached text bounds cover
    /// the stroke.
    public static let highlighterFallbackHeight = 28.0
    /// Default spotlight dim and corner.
    public static let spotlightDimAlpha = 0.55
    public static let spotlightCornerRadius = 12.0
    /// Pencil smoothing passes (Chaikin corner-cutting).
    public static let pencilSmoothingPasses = 2
}
