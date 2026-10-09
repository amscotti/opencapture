import Foundation
import OCCore

extension AnnotationObject: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case type
        case params
        case unknown
    }

    private static let strokeTypes: Set<String> = ["arrow", "line", "shape", "pencil", "highlighter"]
    private static let textTypes: Set<String> = ["text", "counter"]
    private static let effectTypes: Set<String> = ["spotlight", "obscure", "image"]

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let type = try container.decode(String.self, forKey: .type)
        if Self.strokeTypes.contains(type) {
            self = try Self.decodeStrokeObject(id: id, type: type, from: container)
        } else if Self.textTypes.contains(type) {
            self = try Self.decodeTextObject(id: id, type: type, from: container)
        } else if Self.effectTypes.contains(type) {
            self = try Self.decodeEffectObject(id: id, type: type, from: container)
        } else {
            // Compatible preservation: keep the raw params so a resave
            // never drops a future object type.
            let raw = try container.decodeIfPresent([String: JSONValue].self, forKey: .params) ?? [:]
            self = .unknown(id: id, type: type, raw: raw)
        }
    }

    private static func decodeStrokeObject(
        id: UUID, type: String, from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> AnnotationObject {
        switch type {
        case "arrow":
            return .arrow(id: id, object: try container.decode(ArrowObject.self, forKey: .params))
        case "line":
            return .line(id: id, object: try container.decode(LineObject.self, forKey: .params))
        case "shape":
            return .shape(id: id, object: try container.decode(ShapeObject.self, forKey: .params))
        case "pencil":
            return .pencil(id: id, object: try container.decode(PencilObject.self, forKey: .params))
        default:
            return .highlighter(
                id: id, object: try container.decode(HighlighterObject.self, forKey: .params))
        }
    }

    private static func decodeTextObject(
        id: UUID, type: String, from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> AnnotationObject {
        if type == "text" {
            return .text(id: id, object: try container.decode(TextObject.self, forKey: .params))
        }
        return .counter(id: id, object: try container.decode(CounterObject.self, forKey: .params))
    }

    private static func decodeEffectObject(
        id: UUID, type: String, from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> AnnotationObject {
        switch type {
        case "spotlight":
            return .spotlight(id: id, object: try container.decode(SpotlightObject.self, forKey: .params))
        case "obscure":
            return .obscure(id: id, object: try container.decode(ObscureObject.self, forKey: .params))
        default:
            return .image(id: id, object: try container.decode(ImageObject.self, forKey: .params))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(typeName, forKey: .type)
        try encodeParams(into: &container)
    }

    private func encodeParams(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
        switch self {
        case .arrow(_, let object):
            try container.encode(object, forKey: .params)
        case .line(_, let object):
            try container.encode(object, forKey: .params)
        case .shape(_, let object):
            try container.encode(object, forKey: .params)
        case .pencil(_, let object):
            try container.encode(object, forKey: .params)
        case .highlighter(_, let object):
            try container.encode(object, forKey: .params)
        default:
            try encodeRemainingParams(into: &container)
        }
    }

    private func encodeRemainingParams(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
        switch self {
        case .text(_, let object):
            try container.encode(object, forKey: .params)
        case .counter(_, let object):
            try container.encode(object, forKey: .params)
        case .spotlight(_, let object):
            try container.encode(object, forKey: .params)
        case .obscure(_, let object):
            try container.encode(object, forKey: .params)
        case .image(_, let object):
            try container.encode(object, forKey: .params)
        case .unknown(_, _, let raw):
            try container.encode(raw, forKey: .params)
        default:
            throw OCError(code: .annotationInvalid, details: ["reason": "unencodable-object"])
        }
    }
}
