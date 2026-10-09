import Foundation

/// Opaque preset envelope shared by every preset owner (annotation
/// styles, backgrounds, and later capture presets).
///
/// The settings layer stores envelopes without understanding their
/// payloads; each owning module encodes, decodes, and validates its
/// own payload data. A corrupt payload fails that preset only — it
/// never breaks settings load.
public struct PresetEnvelope: Sendable, Hashable, Equatable, Codable {
    /// Owning module's payload identifier, e.g. `"annotation-style.v1"`.
    public var kind: String
    public var name: String
    public var payload: Data
    public var createdAt: Date

    public init(kind: String, name: String, payload: Data, createdAt: Date = Date()) {
        self.kind = kind
        self.name = name
        self.payload = payload
        self.createdAt = createdAt
    }
}
