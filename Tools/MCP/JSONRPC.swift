import Foundation
import OCCore

/// Recursive Sendable JSON value used for Foundation-only MCP schemas and payloads.
public enum JSONRPCValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONRPCValue])
    case object([String: JSONRPCValue])

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let value): return value
        case .integer(let value): return Double(value)
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .integer(let value): return Int(exactly: value)
        case .number(let value): return value.rounded() == value ? Int(exactly: value) : nil
        default: return nil
        }
    }

    public var arrayValue: [JSONRPCValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONRPCValue]? {
        if case .object(let value) = self { return value }
        return nil
    }
}

extension JSONRPCValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let integer = try? container.decode(Int64.self) {
            self = .integer(integer)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONRPCValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONRPCValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .integer(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }
}

public enum JSONRPCID: Sendable, Equatable, Codable {
    case integer(Int64)
    case string(String)
    case null

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let integer = try? container.decode(Int64.self) {
            self = .integer(integer)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid JSON-RPC id")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .integer(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }
}

public struct JSONRPCRequest: Sendable, Codable {
    public let jsonrpc: String
    public let id: JSONRPCID?
    public let method: String
    public let params: JSONRPCValue?

    public init(jsonrpc: String = "2.0", id: JSONRPCID?, method: String, params: JSONRPCValue? = nil) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.method = method
        self.params = params
    }
}

public struct JSONRPCErrorObject: Sendable, Equatable, Codable {
    public let code: Int
    public let message: String
    public let data: JSONRPCValue?

    public init(code: Int, message: String, data: JSONRPCValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603
}

public struct JSONRPCResponse: Sendable, Codable {
    public let jsonrpc: String
    public let id: JSONRPCID
    public let result: JSONRPCValue?
    public let error: JSONRPCErrorObject?

    public init(id: JSONRPCID, result: JSONRPCValue) {
        jsonrpc = "2.0"
        self.id = id
        self.result = result
        error = nil
    }

    public init(id: JSONRPCID, error: JSONRPCErrorObject) {
        jsonrpc = "2.0"
        self.id = id
        result = nil
        self.error = error
    }
}

/// Protocol-level failure (returns JSON-RPC error object rather than tool `isError`).
public struct MCPProtocolError: Error, Sendable, Equatable {
    public let code: Int
    public let message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    public static func invalidParams(_ message: String) -> MCPProtocolError {
        MCPProtocolError(code: JSONRPCErrorObject.invalidParams, message: message)
    }

    public static func methodNotFound(_ message: String) -> MCPProtocolError {
        MCPProtocolError(code: JSONRPCErrorObject.methodNotFound, message: message)
    }
}

public struct MCPToolDefinition: Sendable, Equatable {
    public let name: String
    public let description: String
    public let inputSchema: JSONRPCValue

    public init(name: String, description: String, inputSchema: JSONRPCValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }

    public func toJSONValue() -> JSONRPCValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "inputSchema": inputSchema,
        ])
    }
}

public struct MCPToolResult: Sendable, Equatable {
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    public static func json(_ value: JSONRPCValue, isError: Bool = false) -> MCPToolResult {
        MCPToolResult(text: JSONRPCCodec.encodeCompactString(value), isError: isError)
    }

    public static func ocError(_ error: OCError, message: String? = nil) -> MCPToolResult {
        var details: [String: JSONRPCValue] = [:]
        for (key, value) in error.details {
            details[key] = .string(value)
        }
        return .json(
            .object([
                "code": .string(error.code.rawValue),
                "message": .string(message ?? defaultMessage(for: error.code)),
                "details": .object(details),
            ]),
            isError: true)
    }

    private static func defaultMessage(for code: OCError.Code) -> String {
        switch code {
        case .fileNotFound:
            return "File not found."
        case .capturePermissionDenied:
            return "Screen Recording permission is denied for the calling process."
        case .encoderUnavailable:
            return "Encoder unavailable for the requested format; use png, jpeg, or heic."
        case .annotationInvalid:
            return "Annotation document could not be rendered."
        case .historyCorrupt:
            return "History index is missing, unreadable, or an unsupported version; see details.reason."
        case .studioRenderFailed:
            return "Studio frame or video render failed; see details.reason."
        case .studioExportCancelled:
            return "Studio export was cancelled."
        case .studioExportFailed:
            return "Studio export failed; see details.stage."
        default:
            return code.rawValue
        }
    }

    public func toJSONValue() -> JSONRPCValue {
        var payload: [String: JSONRPCValue] = [
            "content": .array([
                .object([
                    "type": .string("text"),
                    "text": .string(text),
                ])
            ])
        ]
        if isError {
            payload["isError"] = .bool(true)
        }
        return .object(payload)
    }
}

public enum JSONRPCCodec {
    public static func encodeLine(_ response: JSONRPCResponse) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data =
            (try? encoder.encode(response))
            ?? Data("{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"encode failed\"}}".utf8)
        return data + Data([0x0A])
    }

    public static func encodeCompactString(_ value: JSONRPCValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    public static func decodeRequest(line: Data) throws -> JSONRPCRequest {
        let decoder = JSONDecoder()
        return try decoder.decode(JSONRPCRequest.self, from: line)
    }
}
