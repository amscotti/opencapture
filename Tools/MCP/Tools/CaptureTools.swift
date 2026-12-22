import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCExport
import OCPlatform
import OCSettings

/// Non-prompting Screen Recording preflight seam.
public protocol PermissionChecking: Sendable {
    func hasScreenRecordingPermission() -> Bool
}

public struct SystemScreenPermissionChecker: PermissionChecking {
    public init() {}

    public func hasScreenRecordingPermission() -> Bool {
        // Non-prompting preflight: never calls `verifyCaptureAccess()`,
        // which may trigger CGRequestScreenCaptureAccess().
        SystemPermissionBackend().query(.screenRecording) == .granted
    }
}

public struct CaptureDisplayTool: MCPToolHandler {
    private let policy: PathPolicy
    private let permissions: any PermissionChecking
    private let gateway: any SCKGateway

    public init(
        policy: PathPolicy,
        permissions: any PermissionChecking = SystemScreenPermissionChecker(),
        gateway: any SCKGateway = LiveSCKGateway()
    ) {
        self.policy = policy
        self.permissions = permissions
        self.gateway = gateway
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "capture_display",
            description:
                "Captures a full display to a local image file using the MCP host's Screen Recording TCC grant (requires --allow-capture).",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("outputPath")]),
                "properties": .object([
                    "displayIndex": .object(["type": .string("integer")]),
                    "excludeWindowIds": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("integer")]),
                    ]),
                    "outputPath": .object(["type": .string("string")]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("png"), .string("jpeg"), .string("heic"), .string("webp")]),
                    ]),
                    "quality": .object(["type": .string("number")]),
                    "overwrite": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        guard permissions.hasScreenRecordingPermission() else {
            return .ocError(
                OCError(code: .capturePermissionDenied, recovery: .openSettings),
                message: "Grant Screen Recording to the MCP host process or wait for Phase 2 app-owned XPC helper")
        }
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))
        let displayIndex = try MCPArgumentHelpers.optionalInt(arguments, "displayIndex") ?? 0
        guard displayIndex >= 0 else {
            throw MCPProtocolError.invalidParams("displayIndex must be non-negative")
        }
        let excludedInts = try MCPArgumentHelpers.optionalIntArray(arguments, "excludeWindowIds") ?? []
        let excludedIDs = try excludedInts.map { value -> UInt32 in
            guard let id = UInt32(exactly: value) else {
                throw MCPProtocolError.invalidParams("excludeWindowIds must contain valid UInt32 window IDs")
            }
            return id
        }
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)

        let service = CaptureService(gateway: gateway)
        let content = try await service.shareableContent()
        guard displayIndex < content.displays.count else {
            throw OCError(code: .displayUnavailable, details: ["displayIndex": String(displayIndex)])
        }
        let display = content.displays[displayIndex]
        let frame = CaptureGeometryHelper.displayFrame(for: display)
        let request = DisplayCaptureRequest(
            display: frame, excludingWindowIDs: excludedIDs, notchStripPoints: 0, cropNotch: false,
            options: CaptureOptions())
        let captured = try await service.captureDisplay(request)
        let encoded = try ImageIOHelpers.encodeAndWrite(
            captured.image, to: outputURL, format: format, quality: quality, overwrite: overwrite)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "displayId": .integer(Int64(display.displayID)),
                "pixelWidth": .integer(Int64(encoded.pixelWidth)),
                "pixelHeight": .integer(Int64(encoded.pixelHeight)),
                "byteCount": .integer(Int64(encoded.byteCount)),
            ]))
    }
}

public struct CaptureRegionTool: MCPToolHandler {
    private let policy: PathPolicy
    private let permissions: any PermissionChecking
    private let gateway: any SCKGateway

    public init(
        policy: PathPolicy,
        permissions: any PermissionChecking = SystemScreenPermissionChecker(),
        gateway: any SCKGateway = LiveSCKGateway()
    ) {
        self.policy = policy
        self.permissions = permissions
        self.gateway = gateway
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "capture_region",
            description:
                "Captures a Quartz point rectangle to a local image file using the MCP host's Screen Recording TCC grant (requires --allow-capture).",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([
                    .string("x"), .string("y"), .string("width"), .string("height"), .string("outputPath"),
                ]),
                "properties": .object([
                    "x": .object(["type": .string("number")]),
                    "y": .object(["type": .string("number")]),
                    "width": .object(["type": .string("number")]),
                    "height": .object(["type": .string("number")]),
                    "excludeWindowIds": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("integer")]),
                    ]),
                    "outputPath": .object(["type": .string("string")]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("png"), .string("jpeg"), .string("heic"), .string("webp")]),
                    ]),
                    "quality": .object(["type": .string("number")]),
                    "overwrite": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        guard permissions.hasScreenRecordingPermission() else {
            return .ocError(
                OCError(code: .capturePermissionDenied, recovery: .openSettings),
                message: "Grant Screen Recording to the MCP host process or wait for Phase 2 app-owned XPC helper")
        }
        let x = try MCPArgumentHelpers.requireDouble(arguments, "x")
        let y = try MCPArgumentHelpers.requireDouble(arguments, "y")
        let width = try MCPArgumentHelpers.requireDouble(arguments, "width")
        let height = try MCPArgumentHelpers.requireDouble(arguments, "height")
        guard width >= 1, height >= 1 else {
            throw MCPProtocolError.invalidParams("width and height must be >= 1")
        }
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))
        let excludedInts = try MCPArgumentHelpers.optionalIntArray(arguments, "excludeWindowIds") ?? []
        let excludedIDs = try excludedInts.map { value -> UInt32 in
            guard let id = UInt32(exactly: value) else {
                throw MCPProtocolError.invalidParams("excludeWindowIds must contain valid UInt32 window IDs")
            }
            return id
        }
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)

        let service = CaptureService(gateway: gateway)
        let content = try await service.shareableContent()
        let frames = content.displays.map(CaptureGeometryHelper.displayFrame(for:))
        guard !frames.isEmpty else {
            throw OCError(code: .displayUnavailable)
        }
        let rect = CGRect(x: x, y: y, width: width, height: height)
        guard let selection = OCGeometry.classifySelection(rect, displays: frames) else {
            throw OCError(code: .invalidSelection, details: ["reason": "outside-displays"])
        }
        let request = AreaCaptureRequest(
            selection: selection, displays: frames, excludingWindowIDs: excludedIDs, options: CaptureOptions())
        let captured = try await service.captureArea(request)
        let encoded = try ImageIOHelpers.encodeAndWrite(
            captured.image, to: outputURL, format: format, quality: quality, overwrite: overwrite)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "pixelWidth": .integer(Int64(encoded.pixelWidth)),
                "pixelHeight": .integer(Int64(encoded.pixelHeight)),
                "byteCount": .integer(Int64(encoded.byteCount)),
            ]))
    }
}

private enum CaptureGeometryHelper {
    static func displayFrame(for display: ShareableDisplay) -> OCDisplayFrame {
        let ratio =
            display.frameQuartzPoints.width > 0
            ? Double(display.pixelWidth) / Double(display.frameQuartzPoints.width)
            : 1
        return OCDisplayFrame(
            displayID: display.displayID,
            framePoints: display.frameQuartzPoints,
            scale: OCScale(pixelsPerPoint: ratio))
    }
}
