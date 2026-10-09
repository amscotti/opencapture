import Foundation
import OCCore

/// Annotation style preset payload: one tool's reusable style. Stored
/// inside `PresetEnvelope`s the settings layer treats opaquely.
/// Capture-time auto-apply is a separate system and never reads these.
public struct AnnotationStylePreset: Sendable, Hashable, Equatable, Codable {
    public static let envelopeKind = "annotation-style.v1"

    /// Tool this preset applies to, e.g. `"arrow"`, `"text"`.
    public var tool: String
    public var color: AnnotationColor
    public var lineWidth: Double
    public var fontSize: Double
    public var arrowStyle: ArrowStyleID?
    public var textStyle: TextStyleID?
    public var counterStyle: CounterStyleID?

    public init(
        tool: String, color: AnnotationColor, lineWidth: Double = 4, fontSize: Double = 24,
        arrowStyle: ArrowStyleID? = nil, textStyle: TextStyleID? = nil, counterStyle: CounterStyleID? = nil
    ) {
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.arrowStyle = arrowStyle
        self.textStyle = textStyle
        self.counterStyle = counterStyle
    }
}

public enum AnnotationStylePresets {
    public static func envelope(name: String, preset: AnnotationStylePreset) throws -> PresetEnvelope {
        let data = try JSONEncoder().encode(preset)
        return PresetEnvelope(kind: AnnotationStylePreset.envelopeKind, name: name, payload: data)
    }

    /// Decodes one envelope. Returns nil for foreign kinds or corrupt
    /// payloads; a bad preset never breaks its neighbors.
    public static func decode(_ envelope: PresetEnvelope) -> AnnotationStylePreset? {
        guard envelope.kind == AnnotationStylePreset.envelopeKind else {
            return nil
        }
        return try? JSONDecoder().decode(AnnotationStylePreset.self, from: envelope.payload)
    }
}
