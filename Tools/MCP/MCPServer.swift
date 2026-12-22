import Darwin
import Foundation
import OCCore

/// Clean upgrade boundary for Phase 2 (direct engine execution today,
/// `NSXPCConnection` bridge later without changing JSON-RPC schemas).
public protocol MCPToolHandler: Sendable {
    var definition: MCPToolDefinition { get }
    func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult
}

/// Logs identifiers, error codes, and timings strictly to `stderr`.
/// Never logs captured pixels, OCR text, file contents, or keystrokes.
public final class MCPLogger: @unchecked Sendable {
    private let handle: FileHandle?
    private let lock = NSLock()

    public init(handle: FileHandle? = .standardError) {
        self.handle = handle
    }

    public func log(tool: String, status: String, code: String? = nil, durationMs: Double? = nil) {
        guard let handle else { return }
        var parts = ["opencapture-mcp", "tool=\(tool)", "status=\(status)"]
        if let code {
            parts.append("code=\(code)")
        }
        if let durationMs {
            parts.append(String(format: "ms=%.2f", durationMs))
        }
        let line = parts.joined(separator: " ") + "\n"
        lock.withLock {
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }

    public func note(_ message: String) {
        guard let handle else { return }
        let line = "opencapture-mcp \(message)\n"
        lock.withLock {
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}

public enum MCPArgumentHelpers {
    public static func requireString(_ args: [String: JSONRPCValue], _ key: String) throws -> String {
        guard let value = args[key]?.stringValue, !value.isEmpty else {
            throw MCPProtocolError.invalidParams("Missing or invalid string parameter: \(key)")
        }
        return value
    }

    public static func optionalString(_ args: [String: JSONRPCValue], _ key: String) throws -> String? {
        guard let raw = args[key] else { return nil }
        if case .null = raw { return nil }
        guard let value = raw.stringValue else {
            throw MCPProtocolError.invalidParams("Expected string parameter: \(key)")
        }
        return value
    }

    public static func optionalBool(_ args: [String: JSONRPCValue], _ key: String, default fallback: Bool = false)
        throws -> Bool
    {
        guard let raw = args[key] else { return fallback }
        if case .null = raw { return fallback }
        guard let value = raw.boolValue else {
            throw MCPProtocolError.invalidParams("Expected boolean parameter: \(key)")
        }
        return value
    }

    public static func optionalInt(_ args: [String: JSONRPCValue], _ key: String) throws -> Int? {
        guard let raw = args[key] else { return nil }
        if case .null = raw { return nil }
        guard let value = raw.intValue else {
            throw MCPProtocolError.invalidParams("Expected integer parameter: \(key)")
        }
        return value
    }

    public static func requireDouble(_ args: [String: JSONRPCValue], _ key: String) throws -> Double {
        guard let value = args[key]?.doubleValue, value.isFinite else {
            throw MCPProtocolError.invalidParams("Missing or invalid numeric parameter: \(key)")
        }
        return value
    }

    public static func optionalDouble(_ args: [String: JSONRPCValue], _ key: String) throws -> Double? {
        guard let raw = args[key] else { return nil }
        if case .null = raw { return nil }
        guard let value = raw.doubleValue, value.isFinite else {
            throw MCPProtocolError.invalidParams("Expected numeric parameter: \(key)")
        }
        return value
    }

    public static func requireStringArray(_ args: [String: JSONRPCValue], _ key: String) throws -> [String] {
        guard let items = args[key]?.arrayValue else {
            throw MCPProtocolError.invalidParams("Missing or invalid array parameter: \(key)")
        }
        return try items.map { item in
            guard let string = item.stringValue else {
                throw MCPProtocolError.invalidParams("Expected array of strings for parameter: \(key)")
            }
            return string
        }
    }

    public static func optionalStringArray(_ args: [String: JSONRPCValue], _ key: String) throws -> [String]? {
        guard let raw = args[key] else { return nil }
        if case .null = raw { return nil }
        guard let items = raw.arrayValue else {
            throw MCPProtocolError.invalidParams("Expected array of strings for parameter: \(key)")
        }
        return try items.map { item in
            guard let string = item.stringValue else {
                throw MCPProtocolError.invalidParams("Expected array of strings for parameter: \(key)")
            }
            return string
        }
    }

    public static func optionalIntArray(_ args: [String: JSONRPCValue], _ key: String) throws -> [Int]? {
        guard let raw = args[key] else { return nil }
        if case .null = raw { return nil }
        guard let items = raw.arrayValue else {
            throw MCPProtocolError.invalidParams("Expected array of integers for parameter: \(key)")
        }
        return try items.map { item in
            guard let value = item.intValue else {
                throw MCPProtocolError.invalidParams("Expected array of integers for parameter: \(key)")
            }
            return value
        }
    }
}

/// Newline-delimited JSON-RPC 2.0 MCP server over `FileHandle` streams.
public final class MCPServer: @unchecked Sendable {
    public static let protocolVersion = "2024-11-05"
    public static let serverName = "opencapture-mcp"
    public static let serverVersion = "0.1.0"

    private let handlers: [any MCPToolHandler]
    private let handlersByName: [String: any MCPToolHandler]
    private let logger: MCPLogger
    private let writeLock = NSLock()

    public init(tools: [any MCPToolHandler], logger: MCPLogger = MCPLogger()) {
        handlers = tools
        handlersByName = Dictionary(uniqueKeysWithValues: tools.map { ($0.definition.name, $0) })
        self.logger = logger
    }

    /// Runs the blocking line-buffered stdio loop until EOF.
    public func run(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) async {
        var buffer = Data()
        var scratch = [UInt8](repeating: 0, count: 65_536)
        let fd = input.fileDescriptor
        while true {
            let chunk: Data
            let count = scratch.withUnsafeMutableBytes { raw in
                var result = -1
                while true {
                    result = Darwin.read(fd, raw.baseAddress, raw.count)
                    if result < 0 && errno == EINTR { continue }
                    break
                }
                return result
            }
            if count <= 0 {
                chunk = Data()
            } else {
                chunk = Data(bytes: scratch, count: count)
            }
            if chunk.isEmpty {
                if !buffer.isEmpty {
                    let trailing = trimTrailingCR(buffer)
                    buffer.removeAll(keepingCapacity: false)
                    if !trailing.isEmpty, let response = await handleLine(trailing) {
                        write(JSONRPCCodec.encodeLine(response), to: output)
                    }
                }
                break
            }
            buffer.append(chunk)
            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let rawLine = Data(buffer[buffer.startIndex..<newlineIndex])
                buffer.removeSubrange(buffer.startIndex...newlineIndex)
                let line = trimTrailingCR(rawLine)
                if line.isEmpty { continue }
                if let response = await handleLine(line) {
                    write(JSONRPCCodec.encodeLine(response), to: output)
                }
            }
        }
    }

    /// Processes a single JSON-RPC line; returns nil for notifications.
    public func handleLine(_ line: Data) async -> JSONRPCResponse? {
        let request: JSONRPCRequest
        do {
            request = try JSONRPCCodec.decodeRequest(line: line)
        } catch {
            return JSONRPCResponse(
                id: .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorObject.parseError, message: "Parse error"))
        }
        guard request.jsonrpc == "2.0", !request.method.isEmpty else {
            return JSONRPCResponse(
                id: request.id ?? .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorObject.invalidRequest, message: "Invalid JSON-RPC request"))
        }
        guard let id = request.id else {
            // Notifications never receive a response.
            if request.method == "notifications/initialized" {
                logger.note("status=initialized")
            }
            return nil
        }
        return await dispatch(id: id, method: request.method, params: request.params)
    }

    private func dispatch(id: JSONRPCID, method: String, params: JSONRPCValue?) async -> JSONRPCResponse {
        switch method {
        case "initialize":
            return JSONRPCResponse(
                id: id,
                result: .object([
                    "protocolVersion": .string(Self.protocolVersion),
                    "capabilities": .object([
                        "tools": .object(["listChanged": .bool(false)])
                    ]),
                    "serverInfo": .object([
                        "name": .string(Self.serverName),
                        "version": .string(Self.serverVersion),
                    ]),
                ]))
        case "ping":
            return JSONRPCResponse(id: id, result: .object([:]))
        case "tools/list":
            return JSONRPCResponse(
                id: id,
                result: .object([
                    "tools": .array(handlers.map { $0.definition.toJSONValue() })
                ]))
        case "tools/call":
            return await handleToolCall(id: id, params: params)
        default:
            return JSONRPCResponse(
                id: id,
                error: JSONRPCErrorObject(
                    code: JSONRPCErrorObject.methodNotFound,
                    message: "Unknown method: \(method)"))
        }
    }

    private func handleToolCall(id: JSONRPCID, params: JSONRPCValue?) async -> JSONRPCResponse {
        guard
            let object = params?.objectValue,
            let name = object["name"]?.stringValue,
            !name.isEmpty
        else {
            return JSONRPCResponse(
                id: id,
                error: JSONRPCErrorObject(
                    code: JSONRPCErrorObject.invalidParams,
                    message: "tools/call requires params.name"))
        }
        guard let handler = handlersByName[name] else {
            return JSONRPCResponse(
                id: id,
                error: JSONRPCErrorObject(
                    code: JSONRPCErrorObject.methodNotFound,
                    message: "Unknown tool: \(name)"))
        }
        let args: [String: JSONRPCValue]
        if let rawArgs = object["arguments"] {
            guard let dict = rawArgs.objectValue else {
                return JSONRPCResponse(
                    id: id,
                    error: JSONRPCErrorObject(
                        code: JSONRPCErrorObject.invalidParams,
                        message: "tools/call arguments must be an object"))
            }
            args = dict
        } else {
            args = [:]
        }
        let started = CFAbsoluteTimeGetCurrent()
        do {
            let result = try await handler.call(arguments: args)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000
            logger.log(tool: name, status: result.isError ? "tool_error" : "ok", durationMs: elapsedMs)
            return JSONRPCResponse(id: id, result: result.toJSONValue())
        } catch let protocolError as MCPProtocolError {
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000
            logger.log(tool: name, status: "invalid", code: String(protocolError.code), durationMs: elapsedMs)
            return JSONRPCResponse(
                id: id,
                error: JSONRPCErrorObject(code: protocolError.code, message: protocolError.message))
        } catch let ocError as OCError {
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000
            logger.log(tool: name, status: "error", code: ocError.code.rawValue, durationMs: elapsedMs)
            return JSONRPCResponse(id: id, result: MCPToolResult.ocError(ocError).toJSONValue())
        } catch {
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000
            logger.log(tool: name, status: "internal_error", durationMs: elapsedMs)
            return JSONRPCResponse(
                id: id,
                error: JSONRPCErrorObject(
                    code: JSONRPCErrorObject.internalError,
                    message: "Internal tool error"))
        }
    }

    private func write(_ data: Data, to handle: FileHandle) {
        writeLock.withLock {
            try? handle.write(contentsOf: data)
        }
    }

    private func trimTrailingCR(_ data: Data) -> Data {
        if data.last == 0x0D {
            return Data(data.dropLast())
        }
        return data
    }
}

public enum MCPToolRegistry {
    public static func defaultTools(
        config: MCPConfig,
        policy: PathPolicy,
        logger: MCPLogger = MCPLogger()
    ) -> [any MCPToolHandler] {
        var tools: [any MCPToolHandler] = [
            OCRTool(policy: policy),
            ProjectInspectTool(policy: policy),
            AnnotateImageTool(policy: policy),
            ExportImageTool(policy: policy),
            StitchScrollFramesTool(policy: policy),
            StudioListPresetsTool(),
            StudioCreateProjectTool(policy: policy),
            StudioInspectProjectTool(policy: policy),
            StudioUpdateProjectTool(policy: policy),
            StudioRenderFrameTool(policy: policy),
            StudioExportVideoTool(policy: policy, logger: logger),
        ]
        if config.allowHistory {
            tools.append(HistoryListTool(historyRoot: config.historyRoot))
            tools.append(HistoryReportTool(historyRoot: config.historyRoot))
        }
        if config.allowCapture {
            tools.append(CaptureDisplayTool(policy: policy))
            tools.append(CaptureRegionTool(policy: policy))
        }
        if config.allowOpenApp {
            tools.append(OpenInAppTool(policy: policy))
        }
        return tools
    }
}
