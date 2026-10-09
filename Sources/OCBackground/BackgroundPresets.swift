import Foundation
import OCCore

/// Background preset payload: a named `BackgroundStyle` snapshot.
/// Stored inside `PresetEnvelope`s the settings layer treats opaquely.
public struct BackgroundPresetPayload: Sendable, Hashable, Equatable, Codable {
    public static let envelopeKind = "background.v1"

    public var style: BackgroundStyle

    public init(style: BackgroundStyle) {
        self.style = style
    }
}

public enum BackgroundPresets {
    public static func envelope(name: String, style: BackgroundStyle) throws -> PresetEnvelope {
        let payload = BackgroundPresetPayload(style: style)
        let data = try JSONEncoder().encode(payload)
        return PresetEnvelope(kind: BackgroundPresetPayload.envelopeKind, name: name, payload: data)
    }

    /// Decodes one envelope. Returns nil for foreign kinds or corrupt
    /// payloads; a bad preset never breaks its neighbors.
    public static func decode(_ envelope: PresetEnvelope) -> BackgroundPresetPayload? {
        guard envelope.kind == BackgroundPresetPayload.envelopeKind else {
            return nil
        }
        return try? JSONDecoder().decode(BackgroundPresetPayload.self, from: envelope.payload)
    }
}

/// Editable window backgrounds (BGT-07): converts retained window
/// framing metadata into the background style the editor renders, so
/// post-capture background edits reuse the same renderer as the basic
/// path with visually identical results.
public enum WindowBackgroundBridge {
    /// Converts `framing` plus its fill choice into an editor style.
    /// `customAsset` names the project asset for custom-image fills.
    public static func style(
        from framing: WindowFraming, background: BackgroundFill, customAsset: String? = nil
    ) -> BackgroundStyle {
        let effective = framing.effectiveStyle
        let fill: BackgroundFillSpec
        switch effective.background {
        case .none:
            fill = .none
        case .color(let red, let green, let blue, let alpha):
            fill = .color(red: red, green: green, blue: blue, alpha: alpha)
        case .image:
            if let customAsset {
                fill = .customImage(assetName: customAsset)
            } else {
                fill = .none
            }
        }
        // `background` carries the caller's explicit fill choice (plain
        // color, wallpaper, custom image); it wins over the framing
        // record when the two disagree.
        let resolved: BackgroundFillSpec
        switch background {
        case .none:
            resolved = fill
        case .color(let red, let green, let blue, let alpha):
            resolved = .color(red: red, green: green, blue: blue, alpha: alpha)
        case .image:
            resolved = customAsset.map { .customImage(assetName: $0) } ?? fill
        }
        return BackgroundStyle(
            fill: resolved,
            padding: Double(effective.padding),
            alignment: .center,
            aspect: .content,
            contentCornerRadius: Double(effective.contentCornerRadius),
            shadowRadius: Double(effective.shadowRadius),
            shadowOpacity: effective.shadowOpacity,
            shadowOffsetY: Double(effective.shadowOffsetY))
    }
}
