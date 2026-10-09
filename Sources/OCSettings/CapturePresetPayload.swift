import Foundation
import OCCore

/// Typed payload for `capture.v1` preset envelopes: a named bundle of
/// styling and export options auto-applied to captures.
///
/// The envelope stays opaque to the settings store; this codec lives
/// beside it so App and prefs share one definition. Unknown formats
/// decode to nil so a corrupt preset never silently becomes a
/// different capture. Holding Shift at confirm skips the active
/// preset for one shot (the session reads the sampled flag).
public struct CapturePresetPayload: Sendable, Equatable, Codable {
    public static let envelopeKind = "capture.v1"

    /// Image format token (`png`, `jpeg`, `heic`).
    public var format: String
    /// Window framing (background style + padding).
    public var framing: WindowFramingPrefs

    public init(format: String, framing: WindowFramingPrefs) {
        self.format = format
        self.framing = framing
    }

    public static func envelope(name: String, payload: CapturePresetPayload) throws -> PresetEnvelope {
        let data = try JSONEncoder().encode(payload)
        return PresetEnvelope(kind: envelopeKind, name: name, payload: data)
    }

    public static func decode(_ envelope: PresetEnvelope) -> CapturePresetPayload? {
        guard envelope.kind == envelopeKind else {
            return nil
        }
        guard let payload = try? JSONDecoder().decode(CapturePresetPayload.self, from: envelope.payload) else {
            return nil
        }
        guard ExportImageFormat(capturePresetFormat: payload.format) != nil else {
            return nil
        }
        return payload
    }
}
