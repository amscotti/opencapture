import Foundation
import OCCore
import OCExport
import OCScroll

public struct StitchScrollFramesTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "stitch_scroll_frames",
            description: "Stitches an ordered list of overlapping local scroll frames into one image.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("framePaths"), .string("outputPath")]),
                "properties": .object([
                    "framePaths": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("string")]),
                    ]),
                    "axis": .object([
                        "type": .string("string"),
                        "enum": .array([.string("vertical"), .string("horizontal")]),
                    ]),
                    "outputPath": .object(["type": .string("string")]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("png"), .string("jpeg"), .string("heic"), .string("webp")]),
                    ]),
                    "quality": .object(["type": .string("number")]),
                    "maxLengthPixels": .object(["type": .string("integer")]),
                    "overwrite": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let framePathStrings = try MCPArgumentHelpers.requireStringArray(arguments, "framePaths")
        guard framePathStrings.count >= 2 else {
            throw MCPProtocolError.invalidParams("framePaths must contain at least 2 images")
        }
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))
        let axisRaw = try MCPArgumentHelpers.optionalString(arguments, "axis") ?? "vertical"
        let axis: ScrollAxis
        switch axisRaw {
        case "vertical": axis = .vertical
        case "horizontal": axis = .horizontal
        default: throw MCPProtocolError.invalidParams("axis must be vertical or horizontal")
        }
        let frameURLs = try framePathStrings.map {
            try policy.validateReadURL($0, parameter: "framePaths", allowedExtensions: PathPolicy.imageExtensions)
        }
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)

        var limits = ScrollLimits()
        if let maxLength = try MCPArgumentHelpers.optionalInt(arguments, "maxLengthPixels") {
            guard maxLength >= 1 else {
                throw MCPProtocolError.invalidParams("maxLengthPixels must be positive")
            }
            limits.maxLongEdgePixels = min(maxLength, limits.maxLongEdgePixels)
        }

        var stitcher = ScrollStitcher(axis: axis, limits: limits)
        for url in frameURLs {
            let image = try ImageIOHelpers.loadCGImage(from: url)
            _ = try stitcher.append(image)
        }
        let stitched = try stitcher.render()
        let encoded = try ImageIOHelpers.encodeAndWrite(
            stitched.image, to: outputURL, format: format, quality: quality, overwrite: overwrite)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "frameCount": .integer(Int64(stitched.frameCount)),
                "pixelWidth": .integer(Int64(encoded.pixelWidth)),
                "pixelHeight": .integer(Int64(encoded.pixelHeight)),
                "byteCount": .integer(Int64(encoded.byteCount)),
                "meanConfidence": .number(stitched.meanConfidence),
                "seamScore": .number(stitched.seamScore),
            ]))
    }
}
