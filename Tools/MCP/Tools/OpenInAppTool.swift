import Foundation
import OCCore
import OCPlatform
import OCSettings

/// Seam for launching validated `opencapture://` URLs without linking `NSWorkspace`.
public protocol URLOpening: Sendable {
    func open(_ url: URL) throws
}

public struct SystemURLOpener: URLOpening {
    public init() {}

    public func open(_ url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [url.absoluteString]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw OCError(
                code: .urlCommandUnavailable,
                details: ["exitStatus": String(process.terminationStatus)])
        }
    }
}

public struct OpenInAppTool: MCPToolHandler {
    private static let allowedCommands: Set<String> = ["annotate", "pin", "settings", "record"]
    private let policy: PathPolicy
    private let opener: any URLOpening

    public init(policy: PathPolicy, opener: any URLOpening = SystemURLOpener()) {
        self.policy = policy
        self.opener = opener
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "open_in_app",
            description:
                "Fire-and-forget handoff to OpenCapture.app via validated opencapture:// URLs (requires --allow-open-app). record only opens the consent-gated setup UI.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("command")]),
                "properties": .object([
                    "command": .object([
                        "type": .string("string"),
                        "enum": .array([.string("annotate"), .string("pin"), .string("settings"), .string("record")]),
                    ]),
                    "file": .object(["type": .string("string")]),
                    "pane": .object(["type": .string("string")]),
                    "mode": .object([
                        "type": .string("string"),
                        "enum": .array([.string("area"), .string("window"), .string("display")]),
                    ]),
                    "gif": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let command = try MCPArgumentHelpers.requireString(arguments, "command").lowercased()
        guard Self.allowedCommands.contains(command) else {
            throw MCPProtocolError.invalidParams("Unsupported open_in_app command: \(command)")
        }

        var queryItems: [URLQueryItem] = []
        if let fileRaw = try MCPArgumentHelpers.optionalString(arguments, "file") {
            guard command == "annotate" || command == "pin" else {
                throw MCPProtocolError.invalidParams("file parameter is only valid for annotate or pin")
            }
            let allowed = command == "pin" ? PathPolicy.imageExtensions : PathPolicy.imageOrProjectExtensions
            let validated = try policy.validateReadURL(fileRaw, parameter: "file", allowedExtensions: allowed)
            queryItems.append(URLQueryItem(name: "file", value: validated.path))
        }
        if let pane = try MCPArgumentHelpers.optionalString(arguments, "pane") {
            guard command == "settings" else {
                throw MCPProtocolError.invalidParams("pane parameter is only valid for settings")
            }
            queryItems.append(URLQueryItem(name: "pane", value: pane))
        }
        if let mode = try MCPArgumentHelpers.optionalString(arguments, "mode") {
            guard command == "record" else {
                throw MCPProtocolError.invalidParams("mode parameter is only valid for record")
            }
            queryItems.append(URLQueryItem(name: "mode", value: mode))
        }
        if arguments["gif"] != nil {
            guard command == "record" else {
                throw MCPProtocolError.invalidParams("gif parameter is only valid for record")
            }
            let gif = try MCPArgumentHelpers.optionalBool(arguments, "gif")
            queryItems.append(URLQueryItem(name: "gif", value: gif ? "true" : "false"))
        }

        var components = URLComponents()
        components.scheme = URLCommandScheme.scheme
        components.host = command
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw MCPProtocolError.invalidParams("Failed to build opencapture:// URL")
        }

        let panes = Set(SettingsPane.allCases.map(\.rawValue))
        switch URLCommandParser.parse(url, settingsPanes: panes) {
        case .success:
            break
        case .failure(let error):
            throw MCPProtocolError.invalidParams("Invalid opencapture:// command: \(error)")
        }

        try opener.open(url)
        return .json(
            .object([
                "dispatched": .bool(true),
                "url": .string(url.absoluteString),
                "note": .string(
                    "Fire-and-forget handoff; silently ignored if urlsEnabled is off in OpenCapture settings. record opens consent-gated setup only."
                ),
            ]))
    }
}
