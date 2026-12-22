import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCExport
import OCSettings

public struct AnnotateImageTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "annotate_image",
            description:
                "Opens a local image or .ocproj, applies validated annotation ops (rectangle, filledRectangle, ellipse, arrow, text, obscure, background), and writes an exported image and/or .ocproj.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("inputPath")]),
                "properties": .object([
                    "inputPath": .object(["type": .string("string")]),
                    "operations": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("object")]),
                    ]),
                    "outputImagePath": .object(["type": .string("string")]),
                    "outputProjectPath": .object(["type": .string("string")]),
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
        let inputRaw = try MCPArgumentHelpers.requireString(arguments, "inputPath")
        let inputURL = try policy.validateReadURL(
            inputRaw, parameter: "inputPath", allowedExtensions: PathPolicy.imageOrProjectExtensions)
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let outputImageRaw = try MCPArgumentHelpers.optionalString(arguments, "outputImagePath")
        let outputProjectRaw = try MCPArgumentHelpers.optionalString(arguments, "outputProjectPath")
        guard outputImageRaw != nil || outputProjectRaw != nil else {
            throw MCPProtocolError.invalidParams("Provide at least one of outputImagePath or outputProjectPath")
        }
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))

        let outputImageURL = try outputImageRaw.map {
            try policy.validateWriteURL(
                $0, parameter: "outputImagePath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)
        }
        let outputProjectURL = try outputProjectRaw.map {
            try policy.validateWriteURL(
                $0, parameter: "outputProjectPath", allowedExtensions: [PathPolicy.projectExtension],
                overwrite: overwrite)
        }

        // Validate all operations before loading/mutating.
        let opValues = arguments["operations"]?.arrayValue ?? []
        if arguments["operations"] != nil, arguments["operations"]?.arrayValue == nil {
            throw MCPProtocolError.invalidParams("operations must be an array")
        }
        let operations = try opValues.map { try AnnotationOpParser.parse($0) }

        var project = try AnnotationProjectLoader.load(from: inputURL)
        var document = project.document
        for operation in operations {
            operation.apply(to: &document)
        }
        project.document = document

        var result: [String: JSONRPCValue] = [:]
        if let outputProjectURL {
            _ = try ProjectStore.save(project, to: outputProjectURL, appVersion: MCPServer.serverVersion)
            result["outputProjectPath"] = .string(outputProjectURL.path)
        }
        if let outputImageURL {
            guard let rendered = AnnotationRenderer.render(document) else {
                throw OCError(code: .annotationInvalid, details: ["reason": "render-failed"])
            }
            let encoded = try ImageIOHelpers.encodeAndWrite(
                rendered, to: outputImageURL, format: format, quality: quality, overwrite: overwrite)
            result["outputImagePath"] = .string(outputImageURL.path)
            result["pixelWidth"] = .integer(Int64(encoded.pixelWidth))
            result["pixelHeight"] = .integer(Int64(encoded.pixelHeight))
            result["byteCount"] = .integer(Int64(encoded.byteCount))
        } else {
            let extent = document.contentExtent
            result["pixelWidth"] = .integer(Int64(extent.width.rounded(.up)))
            result["pixelHeight"] = .integer(Int64(extent.height.rounded(.up)))
        }
        return .json(.object(result))
    }
}

public struct ExportImageTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "export_image",
            description: "Renders and exports a local image or .ocproj to PNG, JPEG, or HEIC (refuses WebP).",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("inputPath"), .string("outputPath")]),
                "properties": .object([
                    "inputPath": .object(["type": .string("string")]),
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
        let inputRaw = try MCPArgumentHelpers.requireString(arguments, "inputPath")
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))
        let inputURL = try policy.validateReadURL(
            inputRaw, parameter: "inputPath", allowedExtensions: PathPolicy.imageOrProjectExtensions)
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)

        let project = try AnnotationProjectLoader.load(from: inputURL)
        guard let rendered = AnnotationRenderer.render(project.document) else {
            throw OCError(code: .annotationInvalid, details: ["reason": "render-failed"])
        }
        let encoded = try ImageIOHelpers.encodeAndWrite(
            rendered, to: outputURL, format: format, quality: quality, overwrite: overwrite)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "format": .string(format.rawValue),
                "pixelWidth": .integer(Int64(encoded.pixelWidth)),
                "pixelHeight": .integer(Int64(encoded.pixelHeight)),
                "byteCount": .integer(Int64(encoded.byteCount)),
            ]))
    }
}

private enum AnnotationProjectLoader {
    static func load(from url: URL) throws -> LoadedProject {
        if url.pathExtension.lowercased() == PathPolicy.projectExtension {
            return try ProjectStore.open(url: url)
        }
        let image = try ImageIOHelpers.loadCGImage(from: url)
        let document = AnnotationDocument(baseImage: image)
        return LoadedProject(
            document: document,
            envelope: ProjectEnvelope(kind: .annotation, appVersion: MCPServer.serverVersion, payload: [:]),
            compatibility: .compatible)
    }
}

private enum AnnotationOp {
    case object(AnnotationObject)
    case background(BackgroundState)

    func apply(to document: inout AnnotationDocument) {
        switch self {
        case .object(let item):
            document.objects.append(item)
            document.revision += 1
        case .background(let state):
            document.background = state
            document.revision += 1
        }
    }
}

private enum AnnotationOpParser {
    static func parse(_ raw: JSONRPCValue) throws -> AnnotationOp {
        guard let dict = raw.objectValue, let type = dict["type"]?.stringValue else {
            throw MCPProtocolError.invalidParams("Each annotation op must be an object with string field 'type'")
        }
        switch type {
        case "rectangle", "filledRectangle", "ellipse":
            let kind: ShapeObject.Kind =
                type == "rectangle" ? .rectangle : (type == "filledRectangle" ? .filledRectangle : .ellipse)
            let rect = try parseRect(dict)
            let color = try parseColor(dict["color"], defaultColor: .red)
            let lineWidth = dict["lineWidth"]?.doubleValue ?? 4
            guard lineWidth.isFinite, lineWidth >= 0 else {
                throw MCPProtocolError.invalidParams("lineWidth must be non-negative")
            }
            return .object(
                .shape(id: UUID(), object: ShapeObject(kind: kind, rect: rect, color: color, lineWidth: lineWidth)))
        case "arrow":
            let start = try parsePoint(dict, xKey: "startX", yKey: "startY")
            let end = try parsePoint(dict, xKey: "endX", yKey: "endY")
            let color = try parseColor(dict["color"], defaultColor: .red)
            let lineWidth = dict["lineWidth"]?.doubleValue ?? 4
            guard lineWidth.isFinite, lineWidth > 0 else {
                throw MCPProtocolError.invalidParams("lineWidth must be positive")
            }
            return .object(
                .arrow(id: UUID(), object: ArrowObject(start: start, end: end, color: color, lineWidth: lineWidth)))
        case "text":
            guard let text = dict["text"]?.stringValue, !text.isEmpty else {
                throw MCPProtocolError.invalidParams("text op requires non-empty string 'text'")
            }
            let rect = try parseRect(dict)
            let fontSize = dict["fontSize"]?.doubleValue ?? 24
            guard fontSize.isFinite, fontSize > 0 else {
                throw MCPProtocolError.invalidParams("fontSize must be positive")
            }
            let color = try parseColor(dict["color"], defaultColor: .black)
            return .object(
                .text(id: UUID(), object: TextObject(text: text, frame: rect, fontSize: fontSize, color: color)))
        case "obscure":
            let rect = try parseRect(dict)
            let effectRaw = dict["effect"]?.stringValue ?? "pixelate"
            guard let effect = ObscureEffect(rawValue: effectRaw) else {
                throw MCPProtocolError.invalidParams("Invalid obscure effect: \(effectRaw)")
            }
            let intensity = dict["intensity"]?.doubleValue ?? 12
            guard intensity.isFinite, intensity > 0 else {
                throw MCPProtocolError.invalidParams("intensity must be positive")
            }
            let fill = try parseColor(dict["color"], defaultColor: .black)
            return .object(
                .obscure(
                    id: UUID(), object: ObscureObject(rect: rect, effect: effect, intensity: intensity, fill: fill)))
        case "background":
            return .background(try parseBackground(dict))
        default:
            throw MCPProtocolError.invalidParams("Unsupported annotation op type: \(type)")
        }
    }

    private static func parseRect(_ dict: [String: JSONRPCValue]) throws -> CodableRect {
        guard
            let x = dict["x"]?.doubleValue, x.isFinite,
            let y = dict["y"]?.doubleValue, y.isFinite,
            let width = dict["width"]?.doubleValue, width.isFinite, width > 0,
            let height = dict["height"]?.doubleValue, height.isFinite, height > 0
        else {
            throw MCPProtocolError.invalidParams("Op requires finite x, y and positive width, height")
        }
        return CodableRect(CGRect(x: x, y: y, width: width, height: height))
    }

    private static func parsePoint(_ dict: [String: JSONRPCValue], xKey: String, yKey: String) throws -> CodablePoint {
        guard
            let x = dict[xKey]?.doubleValue, x.isFinite,
            let y = dict[yKey]?.doubleValue, y.isFinite
        else {
            throw MCPProtocolError.invalidParams("Op requires finite \(xKey) and \(yKey)")
        }
        return CodablePoint(x: x, y: y)
    }

    private static func parseColor(_ raw: JSONRPCValue?, defaultColor: AnnotationColor) throws -> AnnotationColor {
        guard let raw else { return defaultColor }
        guard
            let dict = raw.objectValue,
            let r = (dict["r"] ?? dict["red"])?.doubleValue,
            let g = (dict["g"] ?? dict["green"])?.doubleValue,
            let b = (dict["b"] ?? dict["blue"])?.doubleValue
        else {
            throw MCPProtocolError.invalidParams("color must be an object with numeric r, g, b (0–1)")
        }
        let a = (dict["a"] ?? dict["alpha"])?.doubleValue ?? 1
        guard (0...1).contains(r), (0...1).contains(g), (0...1).contains(b), (0...1).contains(a) else {
            throw MCPProtocolError.invalidParams("color channels must be in 0...1")
        }
        return AnnotationColor(red: r, green: g, blue: b, alpha: a)
    }

    private static func parseBackground(_ dict: [String: JSONRPCValue]) throws -> BackgroundState {
        let padding = dict["padding"]?.doubleValue ?? 48
        let cornerRadius = dict["cornerRadius"]?.doubleValue ?? 12
        let shadowRadius = dict["shadowRadius"]?.doubleValue ?? 40
        let shadowOpacity = dict["shadowOpacity"]?.doubleValue ?? 0.35
        guard padding.isFinite, padding >= 0, cornerRadius.isFinite, cornerRadius >= 0 else {
            throw MCPProtocolError.invalidParams("background padding and cornerRadius must be non-negative")
        }
        let fill: BackgroundFillSpec
        if let colorRaw = dict["color"] {
            let color = try parseColor(colorRaw, defaultColor: .white)
            fill = .color(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        } else if let designID = dict["designID"]?.stringValue {
            fill = .library(designID: designID)
        } else {
            fill = .none
        }
        return .styled(
            BackgroundStyle(
                fill: fill, padding: padding, contentCornerRadius: cornerRadius,
                shadowRadius: shadowRadius, shadowOpacity: shadowOpacity))
    }
}
