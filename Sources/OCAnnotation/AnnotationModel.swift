import CoreGraphics
import Foundation
import OCCore

/// Geometry contract for every annotation object: top-left origin,
/// units are base-image pixels. The renderer flips to Core Graphics
/// coordinates; transforms (crop-shift, resize, rotate, flip) apply in
/// this space so object math never depends on a view transform.
public typealias AnnotationPoint = CGPoint
public typealias AnnotationRect = CGRect
public typealias AnnotationSize = CGSize

/// Serializable RGBA color. Components are 0…1 in the working space;
/// the renderer resolves them against the output color space.
public struct AnnotationColor: Sendable, Hashable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = AnnotationColor(red: 0, green: 0, blue: 0)
    public static let white = AnnotationColor(red: 1, green: 1, blue: 1)
    public static let red = AnnotationColor(red: 0.95, green: 0.2, blue: 0.2)
    public static let blue = AnnotationColor(red: 0.18, green: 0.42, blue: 1)
    public static let yellow = AnnotationColor(red: 1, green: 0.85, blue: 0.2, alpha: 0.45)
    public static let green = AnnotationColor(red: 0.2, green: 0.7, blue: 0.3)

    public func cgColor(in space: CGColorSpace) -> CGColor? {
        if space.model == .rgb,
            let color = CGColor(colorSpace: space, components: [red, green, blue, alpha])
        {
            return color
        }
        return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Arrowhead placement.
public enum ArrowHead: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case end
    case start
    case both
}

/// The four named arrow styles. The defaults catalog pins each style's
/// head geometry and default stroke; the renderer and goldens cover all
/// four, including the curved path.
public enum ArrowStyleID: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case straight
    case doubleHeaded
    case curved
    case elbow
}

/// The seven named text styles. Original specifications: each style pins
/// size, weight, color, and alignment; documents store resolved values
/// so later default changes never rewrite saved text.
public enum TextStyleID: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case title
    case heading
    case body
    case caption
    case quote
    case code
    case marker
}

/// Counter badge styles.
public enum CounterStyleID: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case filledCircle
    case ring
    case roundedSquare
}

/// Obscuring effect. Pixelate and blur are visual effects with
/// intensity controls, never security claims; opaque fill is the
/// privacy redaction primitive.
public enum ObscureEffect: String, Sendable, Hashable, Equatable, Codable {
    /// Block averaging over `intensity`-pixel cells.
    case pixelate
    /// Box blur with radius `intensity` pixels.
    case blur
    /// Solid opaque fill. Fully opaque after every transform.
    case opaqueFill
}

public struct ArrowObject: Sendable, Hashable, Equatable, Codable {
    public var start: CodablePoint
    public var end: CodablePoint
    /// Control point for the curved style, in canvas coordinates.
    public var control: CodablePoint?
    public var style: ArrowStyleID
    public var head: ArrowHead
    public var color: AnnotationColor
    public var lineWidth: Double

    public init(
        start: CodablePoint, end: CodablePoint, control: CodablePoint? = nil,
        style: ArrowStyleID = .straight, head: ArrowHead = .end,
        color: AnnotationColor = .red, lineWidth: Double = 4
    ) {
        self.start = start
        self.end = end
        self.control = control
        self.style = style
        self.head = head
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct LineObject: Sendable, Hashable, Equatable, Codable {
    public var start: CodablePoint
    public var end: CodablePoint
    public var color: AnnotationColor
    public var lineWidth: Double

    public init(start: CodablePoint, end: CodablePoint, color: AnnotationColor = .red, lineWidth: Double = 4) {
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct ShapeObject: Sendable, Hashable, Equatable, Codable {
    public enum Kind: String, Sendable, Hashable, Equatable, Codable {
        case rectangle
        case filledRectangle
        case ellipse
    }

    public var kind: Kind
    public var rect: CodableRect
    public var color: AnnotationColor
    public var lineWidth: Double

    public init(kind: Kind, rect: CodableRect, color: AnnotationColor = .red, lineWidth: Double = 4) {
        self.kind = kind
        self.rect = rect
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct PencilObject: Sendable, Hashable, Equatable, Codable {
    /// Smoothed points (Chaikin corner-cutting applied at commit).
    public var points: [CodablePoint]
    public var color: AnnotationColor
    public var lineWidth: Double

    public init(points: [CodablePoint], color: AnnotationColor = .red, lineWidth: Double = 3) {
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
    }
}

public struct HighlighterObject: Sendable, Hashable, Equatable, Codable {
    public var rect: CodableRect
    public var color: AnnotationColor
    /// True when the rect snapped to cached text bounds; false for the
    /// manual-size fallback path.
    public var snapped: Bool

    public init(rect: CodableRect, color: AnnotationColor = .yellow, snapped: Bool = false) {
        self.rect = rect
        self.color = color
        self.snapped = snapped
    }
}

public struct TextObject: Sendable, Hashable, Equatable, Codable {
    public var text: String
    public var frame: CodableRect
    public var style: TextStyleID
    public var fontSize: Double
    public var color: AnnotationColor

    public init(
        text: String, frame: CodableRect, style: TextStyleID = .body,
        fontSize: Double = 24, color: AnnotationColor = .black
    ) {
        self.text = text
        self.frame = frame
        self.style = style
        self.fontSize = fontSize
        self.color = color
    }
}

public struct CounterObject: Sendable, Hashable, Equatable, Codable {
    public var number: Int
    public var center: CodablePoint
    public var style: CounterStyleID
    public var color: AnnotationColor
    public var diameter: Double

    public init(
        number: Int, center: CodablePoint, style: CounterStyleID = .filledCircle,
        color: AnnotationColor = .red, diameter: Double = 44
    ) {
        self.number = number
        self.center = center
        self.style = style
        self.color = color
        self.diameter = diameter
    }
}

public struct SpotlightObject: Sendable, Hashable, Equatable, Codable {
    public var rect: CodableRect
    public var cornerRadius: Double
    /// Dim alpha applied outside the rect (0…1).
    public var dimAlpha: Double

    public init(rect: CodableRect, cornerRadius: Double = 12, dimAlpha: Double = 0.55) {
        self.rect = rect
        self.cornerRadius = cornerRadius
        self.dimAlpha = dimAlpha
    }
}

public struct ObscureObject: Sendable, Hashable, Equatable, Codable {
    public var rect: CodableRect
    public var effect: ObscureEffect
    /// Cells (pixelate) or radius (blur) in base pixels. Ignored for
    /// opaque fill, which is unconditionally solid.
    public var intensity: Double
    public var fill: AnnotationColor

    public init(
        rect: CodableRect, effect: ObscureEffect, intensity: Double = 12,
        fill: AnnotationColor = .black
    ) {
        self.rect = rect
        self.effect = effect
        self.intensity = intensity
        self.fill = fill
    }
}

public struct ImageObject: Sendable, Hashable, Equatable, Codable {
    /// Asset filename inside the project package (`assets/`).
    public var assetName: String
    public var rect: CodableRect
    public var cornerRadius: Double
    public var opacity: Double
    public var lockAspectRatio: Bool

    public init(
        assetName: String,
        rect: CodableRect,
        cornerRadius: Double = 0,
        opacity: Double = 1,
        lockAspectRatio: Bool = true
    ) {
        self.assetName = assetName
        self.rect = rect
        self.cornerRadius = cornerRadius.isFinite ? max(cornerRadius, 0) : 0
        self.opacity = opacity.isFinite ? min(max(opacity, 0), 1) : 1
        self.lockAspectRatio = lockAspectRatio
    }

    private enum CodingKeys: String, CodingKey {
        case assetName
        case rect
        case cornerRadius
        case opacity
        case lockAspectRatio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let assetName = try container.decode(String.self, forKey: .assetName)
        let rect = try container.decode(CodableRect.self, forKey: .rect)
        let cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        let opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        let lockAspectRatio = try container.decodeIfPresent(Bool.self, forKey: .lockAspectRatio) ?? true
        self.init(
            assetName: assetName,
            rect: rect,
            cornerRadius: cornerRadius,
            opacity: opacity,
            lockAspectRatio: lockAspectRatio)
    }
}

/// One ordered annotation object. Z-order is array order in the
/// document, except counters, which always render on top.
public enum AnnotationObject: Sendable, Hashable, Equatable {
    case arrow(id: UUID, object: ArrowObject)
    case line(id: UUID, object: LineObject)
    case shape(id: UUID, object: ShapeObject)
    case pencil(id: UUID, object: PencilObject)
    case highlighter(id: UUID, object: HighlighterObject)
    case text(id: UUID, object: TextObject)
    case counter(id: UUID, object: CounterObject)
    case spotlight(id: UUID, object: SpotlightObject)
    case obscure(id: UUID, object: ObscureObject)
    case image(id: UUID, object: ImageObject)
    /// A future object type preserved through resave but never
    /// rendered. Keeps compatible projects lossless.
    case unknown(id: UUID, type: String, raw: [String: JSONValue])

    public var id: UUID {
        switch self {
        case .arrow(let id, _): return id
        case .line(let id, _): return id
        case .shape(let id, _): return id
        case .pencil(let id, _): return id
        case .highlighter(let id, _): return id
        case .text(let id, _): return id
        case .counter(let id, _): return id
        case .spotlight(let id, _): return id
        case .obscure(let id, _): return id
        case .image(let id, _): return id
        case .unknown(let id, _, _): return id
        }
    }

    public var typeName: String {
        switch self {
        case .arrow: return "arrow"
        case .line: return "line"
        case .shape: return "shape"
        case .pencil: return "pencil"
        case .highlighter: return "highlighter"
        case .text: return "text"
        case .counter: return "counter"
        case .spotlight: return "spotlight"
        case .obscure: return "obscure"
        case .image: return "image"
        case .unknown(_, let type, _): return type
        }
    }

    public var isCounter: Bool {
        if case .counter = self {
            return true
        }
        return false
    }

    /// Canvas-space bounds used for selection, alignment, and
    /// auto-expanding canvas computation. Nil for unknown types.
    public var bounds: CGRect? {
        switch self {
        case .arrow(_, let object):
            return ArrowHeadGeometry.paintedBounds(for: object)
        case .line(_, let object):
            return Rects.union(
                Rects.point(object.start.cgPoint), Rects.point(object.end.cgPoint))?
                .insetBy(dx: -object.lineWidth, dy: -object.lineWidth)
        case .shape(_, let object):
            return object.rect.cgRect.insetBy(dx: -object.lineWidth, dy: -object.lineWidth)
        case .pencil(_, let object):
            return Rects.bounding(object.points.map { $0.cgPoint })?
                .insetBy(dx: -object.lineWidth, dy: -object.lineWidth)
        case .highlighter(_, let object):
            return object.rect.cgRect
        case .text(_, let object):
            return object.frame.cgRect
        case .counter(_, let object):
            let radius = object.diameter / 2
            return CGRect(
                x: object.center.x - radius, y: object.center.y - radius,
                width: object.diameter, height: object.diameter)
        case .spotlight(_, let object):
            return object.rect.cgRect
        case .obscure(_, let object):
            return object.rect.cgRect
        case .image(_, let object):
            return object.rect.cgRect
        case .unknown:
            return nil
        }
    }
}

enum Rects {
    static func point(_ point: CGPoint) -> CGRect {
        CGRect(origin: point, size: .zero)
    }

    static func union(_ first: CGRect, _ second: CGRect) -> CGRect? {
        first.union(second)
    }

    static func bounding(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first else {
            return nil
        }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { partial, point in
            partial.union(CGRect(origin: point, size: .zero))
        }
    }
}
