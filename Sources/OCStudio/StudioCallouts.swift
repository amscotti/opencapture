import Foundation
import OCRecording

public enum StudioCalloutKind: String, Sendable, Hashable, Equatable, Codable, CaseIterable, Identifiable {
    case text
    case arrow
    case box

    public var id: String { rawValue }
}

public struct StudioCalloutColor: Sendable, Hashable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public static let coral = StudioCalloutColor(red: 0.95, green: 0.26, blue: 0.22)
    public static let blue = StudioCalloutColor(red: 0.16, green: 0.48, blue: 0.98)
    public static let amber = StudioCalloutColor(red: 0.96, green: 0.65, blue: 0.14)
    public static let green = StudioCalloutColor(red: 0.16, green: 0.72, blue: 0.36)
    public static let slate = StudioCalloutColor(red: 0.08, green: 0.11, blue: 0.16)

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clampUnit(red, fallback: 0)
        self.green = Self.clampUnit(green, fallback: 0)
        self.blue = Self.clampUnit(blue, fallback: 0)
        self.alpha = Self.clampUnit(alpha, fallback: 1)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        red = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .red) ?? 0.95, fallback: 0.95)
        green = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .green) ?? 0.26, fallback: 0.26)
        blue = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .blue) ?? 0.22, fallback: 0.22)
        alpha = Self.clampUnit(try container.decodeIfPresent(Double.self, forKey: .alpha) ?? 1, fallback: 1)
    }

    var drawRGBA: CalloutRGBA {
        CalloutRGBA(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func clampUnit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, 0), 1)
    }
}

/// Timed visual annotation anchored in normalized `[0, 1]` source-video
/// coordinates (top-left origin) and scheduled in output timeline seconds.
public struct StudioCallout: Sendable, Hashable, Equatable, Codable, Identifiable {
    public static let defaultFadeDuration = 0.2
    public static let defaultFontSize = 20.0
    public static let defaultStrokeWidth = 4.0
    public static let defaultTextBackgroundOpacity = 0.88
    public static let defaultBoxFillOpacity = 0.14
    public static let defaultCornerRadius = 10.0

    public var id: UUID
    public var kind: StudioCalloutKind
    public var startTime: Double
    public var endTime: Double
    public var fadeDuration: Double
    public var color: StudioCalloutColor
    public var text: String
    public var fontSize: Double
    public var strokeWidth: Double
    public var backgroundOpacity: Double
    public var anchorX: Double
    public var anchorY: Double
    public var startX: Double
    public var startY: Double
    public var endX: Double
    public var endY: Double
    public var curved: Bool
    public var cornerRadius: Double

    public init(
        id: UUID = UUID(),
        kind: StudioCalloutKind,
        startTime: Double,
        endTime: Double,
        fadeDuration: Double = StudioCallout.defaultFadeDuration,
        color: StudioCalloutColor? = nil,
        text: String = "",
        fontSize: Double = StudioCallout.defaultFontSize,
        strokeWidth: Double = StudioCallout.defaultStrokeWidth,
        backgroundOpacity: Double? = nil,
        anchorX: Double = 0.5,
        anchorY: Double = 0.2,
        startX: Double = 0.62,
        startY: Double = 0.32,
        endX: Double = 0.42,
        endY: Double = 0.22,
        curved: Bool = false,
        cornerRadius: Double = StudioCallout.defaultCornerRadius
    ) {
        self.id = id
        self.kind = kind
        let safeStart = Self.clampTime(startTime, fallback: 0)
        let safeEnd = max(Self.clampTime(endTime, fallback: safeStart), safeStart)
        self.startTime = safeStart
        self.endTime = safeEnd
        self.fadeDuration = Self.clampNonNegative(fadeDuration, fallback: Self.defaultFadeDuration)
        self.color = color ?? (kind == .text ? .slate : .coral)
        self.text = text
        self.fontSize = Self.clampRange(fontSize, min: 10, max: 96, fallback: Self.defaultFontSize)
        self.strokeWidth = Self.clampRange(strokeWidth, min: 1, max: 24, fallback: Self.defaultStrokeWidth)
        let defaultBG =
            kind == .text ? Self.defaultTextBackgroundOpacity : (kind == .box ? Self.defaultBoxFillOpacity : 0)
        self.backgroundOpacity = Self.clampRange(backgroundOpacity ?? defaultBG, min: 0, max: 1, fallback: defaultBG)
        self.anchorX = Self.clampUnit(anchorX, fallback: 0.5)
        self.anchorY = Self.clampUnit(anchorY, fallback: 0.2)
        self.startX = Self.clampUnit(startX, fallback: 0.62)
        self.startY = Self.clampUnit(startY, fallback: 0.32)
        self.endX = Self.clampUnit(endX, fallback: 0.42)
        self.endY = Self.clampUnit(endY, fallback: 0.22)
        self.curved = curved
        self.cornerRadius = Self.clampRange(cornerRadius, min: 0, max: 48, fallback: Self.defaultCornerRadius)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decodeIfPresent(StudioCalloutKind.self, forKey: .kind) ?? .text
        let start = try container.decodeIfPresent(Double.self, forKey: .startTime) ?? 0
        let end = try container.decodeIfPresent(Double.self, forKey: .endTime) ?? max(start, 3)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            kind: kind,
            startTime: start,
            endTime: end,
            fadeDuration: try container.decodeIfPresent(Double.self, forKey: .fadeDuration) ?? Self.defaultFadeDuration,
            color: try container.decodeIfPresent(StudioCalloutColor.self, forKey: .color),
            text: try container.decodeIfPresent(String.self, forKey: .text) ?? "",
            fontSize: try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? Self.defaultFontSize,
            strokeWidth: try container.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? Self.defaultStrokeWidth,
            backgroundOpacity: try container.decodeIfPresent(Double.self, forKey: .backgroundOpacity),
            anchorX: try container.decodeIfPresent(Double.self, forKey: .anchorX) ?? 0.5,
            anchorY: try container.decodeIfPresent(Double.self, forKey: .anchorY) ?? 0.2,
            startX: try container.decodeIfPresent(Double.self, forKey: .startX) ?? 0.62,
            startY: try container.decodeIfPresent(Double.self, forKey: .startY) ?? 0.32,
            endX: try container.decodeIfPresent(Double.self, forKey: .endX) ?? 0.42,
            endY: try container.decodeIfPresent(Double.self, forKey: .endY) ?? 0.22,
            curved: try container.decodeIfPresent(Bool.self, forKey: .curved) ?? false,
            cornerRadius: try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? Self.defaultCornerRadius)
    }

    public var duration: Double {
        max(endTime - startTime, 0)
    }

    /// Opacity factor `[0, 1]` at `timelineTime` with linear fade-in/fade-out.
    public func opacity(at timelineTime: Double) -> Double {
        guard timelineTime.isFinite, duration > 0,
            timelineTime >= startTime, timelineTime <= endTime
        else {
            return 0
        }
        let effectiveFade = min(max(fadeDuration, 0), duration / 2)
        guard effectiveFade > 0 else {
            return 1
        }
        if timelineTime < startTime + effectiveFade {
            return (timelineTime - startTime) / effectiveFade
        }
        if timelineTime > endTime - effectiveFade {
            return (endTime - timelineTime) / effectiveFade
        }
        return 1
    }

    public func drawItem(at timelineTime: Double) -> CalloutDrawItem? {
        let factor = opacity(at: timelineTime)
        guard factor > 0.001 else {
            return nil
        }
        let drawKind: CalloutDrawKind = {
            switch kind {
            case .text: return .text
            case .arrow: return .arrow
            case .box: return .box
            }
        }()
        return CalloutDrawItem(
            kind: drawKind,
            opacity: factor,
            color: color.drawRGBA,
            text: text,
            fontSize: fontSize,
            strokeWidth: strokeWidth,
            backgroundOpacity: backgroundOpacity,
            anchorX: anchorX,
            anchorY: anchorY,
            startX: startX,
            startY: startY,
            endX: endX,
            endY: endY,
            curved: curved,
            cornerRadius: cornerRadius)
    }

    public static func activeDrawItems(in callouts: [StudioCallout], at timelineTime: Double) -> [CalloutDrawItem] {
        guard !callouts.isEmpty else {
            return []
        }
        return callouts.compactMap { $0.drawItem(at: timelineTime) }
    }

    private static func clampTime(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return max(value, 0)
    }

    private static func clampNonNegative(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return max(value, 0)
    }

    private static func clampUnit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, 0), 1)
    }

    private static func clampRange(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}
