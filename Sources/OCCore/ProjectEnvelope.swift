import Foundation

/// `.ocproj` manifest envelope (ADR-0007). The envelope and file
/// mechanics live here; `OCAnnotation` and the later Studio module own
/// their payload schemas and validators.
///
/// ```json
/// {
///   "formatVersion": 1,
///   "minimumReaderVersion": 1,
///   "kind": "annotation",
///   "created": "2026-10-06T00:00:00Z",
///   "appVersion": "0.1.0",
///   "payload": { … },
///   "unknownFields": { … }
/// }
/// ```
public struct ProjectEnvelope: Sendable, Equatable, Codable {
    /// Current writer version for annotation projects.
    public static let currentFormatVersion = 1
    /// Highest major version this build can open. Newer majors are
    /// refused without touching the stored bytes.
    public static let maximumReadableMajor = 1

    public var formatVersion: Int
    public var minimumReaderVersion: Int
    public var kind: ProjectKind
    public var created: Date
    public var appVersion: String
    /// Owner-module payload. Unknown optional keys inside the payload
    /// are preserved by the owning module, not here.
    public var payload: JSONObject
    /// Top-level keys this build does not understand, carried
    /// byte-identically through compatible resaves.
    public var unknownFields: JSONObject

    public init(
        formatVersion: Int = ProjectEnvelope.currentFormatVersion,
        minimumReaderVersion: Int = ProjectEnvelope.currentFormatVersion,
        kind: ProjectKind,
        created: Date = Date(),
        appVersion: String,
        payload: JSONObject = [:],
        unknownFields: JSONObject = [:]
    ) {
        self.formatVersion = formatVersion
        self.minimumReaderVersion = minimumReaderVersion
        self.kind = kind
        self.created = created
        self.appVersion = appVersion
        self.payload = payload
        self.unknownFields = unknownFields
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case minimumReaderVersion
        case kind
        case created
        case appVersion
        case payload
        case unknownFields
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        minimumReaderVersion =
            try container.decodeIfPresent(Int.self, forKey: .minimumReaderVersion) ?? formatVersion
        kind = try container.decode(ProjectKind.self, forKey: .kind)
        created = try container.decode(Date.self, forKey: .created)
        appVersion = try container.decode(String.self, forKey: .appVersion)
        payload = try container.decode(JSONObject.self, forKey: .payload)
        unknownFields = try container.decodeIfPresent(JSONObject.self, forKey: .unknownFields) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(minimumReaderVersion, forKey: .minimumReaderVersion)
        try container.encode(kind, forKey: .kind)
        try container.encode(created, forKey: .created)
        try container.encode(appVersion, forKey: .appVersion)
        try container.encode(payload, forKey: .payload)
        if !unknownFields.isEmpty {
            try container.encode(unknownFields, forKey: .unknownFields)
        }
    }
}

/// Editable project flavor. Studio arrives later; unknown kinds are
/// refused cleanly rather than guessed.
public enum ProjectKind: String, Sendable, Equatable, Codable {
    case annotation
    case studio
}

/// A JSON object with stable key ordering for deterministic saves.
public struct JSONObject: Sendable, Hashable, Equatable, Codable, ExpressibleByDictionaryLiteral {
    public var storage: [String: JSONValue]

    public init(_ storage: [String: JSONValue] = [:]) {
        self.storage = storage
    }

    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self.storage = Dictionary(uniqueKeysWithValues: elements)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        storage = try container.decode([String: JSONValue].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storage)
    }

    public subscript(key: String) -> JSONValue? {
        get { storage[key] }
        set { storage[key] = newValue }
    }

    public var isEmpty: Bool {
        storage.isEmpty
    }
}

/// A JSON value. Only the shapes manifests and payloads use.
public enum JSONValue: Sendable, Hashable, Equatable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }
}

/// Envelope compatibility verdict for one stored manifest.
public enum ProjectCompatibility: Sendable, Equatable {
    /// Safe to open and resave.
    case compatible
    /// Newer than this build: open read-only with an explanation or
    /// refuse; never silently rewrite.
    case newerRequiresReader(version: Int)
    /// The payload kind belongs to a module this build lacks.
    case unsupportedKind(String)

    /// Negotiates `envelope` against this build's reader.
    public static func negotiate(_ envelope: ProjectEnvelope, supportedKinds: Set<ProjectKind>) -> ProjectCompatibility
    {
        if !supportedKinds.contains(envelope.kind) {
            return .unsupportedKind(envelope.kind.rawValue)
        }
        if envelope.formatVersion > ProjectEnvelope.maximumReadableMajor {
            return .newerRequiresReader(version: envelope.formatVersion)
        }
        // A same-major manifest written by a build requiring newer
        // reader features must not open read/write here: a save would
        // rewrite it as this build's version, silently dropping the
        // features that file said it required (§5.6).
        if envelope.minimumReaderVersion > ProjectEnvelope.currentFormatVersion {
            return .newerRequiresReader(version: envelope.minimumReaderVersion)
        }
        return .compatible
    }
}

/// Package layout constants for `.ocproj` directory packages.
public enum ProjectPackageLayout {
    public static let manifestFilename = "manifest.json"
    public static let assetsDirectory = "assets"
    public static let thumbnailFilename = "thumbnail.png"
    /// Hard limits validated before any media loads.
    public static let maxManifestBytes = 8 * 1_024 * 1_024
    public static let maxAssetBytes = 512 * 1_024 * 1_024
    public static let maxAssetCount = 64
}
