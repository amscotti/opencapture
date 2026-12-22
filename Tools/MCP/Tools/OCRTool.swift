import CoreGraphics
import Foundation
import OCCore
import OCText

public struct OCRTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "ocr_image",
            description:
                "Recognizes text in a local image using Apple Vision (headless, no TCC required). Returns normalized top-left boundingBox (0...1) and top-left pixelBox ready for annotate_image.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("inputPath")]),
                "properties": .object([
                    "inputPath": .object(["type": .string("string")]),
                    "level": .object([
                        "type": .string("string"),
                        "enum": .array([.string("accurate"), .string("fast")]),
                    ]),
                    "languages": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("string")]),
                    ]),
                    "minimumConfidence": .object(["type": .string("number")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let inputRaw = try MCPArgumentHelpers.requireString(arguments, "inputPath")
        let inputURL = try policy.validateReadURL(
            inputRaw, parameter: "inputPath", allowedExtensions: PathPolicy.imageExtensions)
        let levelRaw = try MCPArgumentHelpers.optionalString(arguments, "level") ?? "accurate"
        let level: VisionTextRecognizer.Level
        switch levelRaw {
        case "accurate": level = .accurate
        case "fast": level = .fast
        default: throw MCPProtocolError.invalidParams("level must be accurate or fast")
        }
        let languages = try MCPArgumentHelpers.optionalStringArray(arguments, "languages") ?? []
        let minimumConfidence = try MCPArgumentHelpers.optionalDouble(arguments, "minimumConfidence") ?? 0
        guard minimumConfidence >= 0, minimumConfidence <= 1 else {
            throw MCPProtocolError.invalidParams("minimumConfidence must be between 0 and 1")
        }
        let image = try ImageIOHelpers.loadCGImage(from: inputURL)
        let recognizer = VisionTextRecognizer(
            level: level, languages: languages, minimumConfidence: Float(minimumConfidence))
        let recognized = try await recognizer.recognize(image)
        let imageWidth = Double(image.width)
        let imageHeight = Double(image.height)
        let blocks: [JSONRPCValue] = recognized.blocks.map { block in
            let nx = Double(block.bounds.origin.x)
            let ny = Double(block.bounds.origin.y)
            let nw = Double(block.bounds.size.width)
            let nh = Double(block.bounds.size.height)
            return .object([
                "text": .string(block.text),
                "confidence": .number(Double(block.confidence)),
                "boundingBox": .object([
                    "x": .number(nx),
                    "y": .number(ny),
                    "width": .number(nw),
                    "height": .number(nh),
                ]),
                "pixelBox": .object([
                    "x": .number((nx * imageWidth).rounded()),
                    "y": .number((ny * imageHeight).rounded()),
                    "width": .number((nw * imageWidth).rounded()),
                    "height": .number((nh * imageHeight).rounded()),
                ]),
            ])
        }
        return .json(
            .object([
                "text": .string(recognized.fullText(keepLineBreaks: true)),
                "coordinateSpace": .string("normalizedTopLeft"),
                "blocks": .array(blocks),
                "pixelWidth": .integer(Int64(image.width)),
                "pixelHeight": .integer(Int64(image.height)),
            ]))
    }
}
