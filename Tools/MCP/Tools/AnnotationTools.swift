import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCExport
import OCSettings

public struct ProjectInspectTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "project_inspect",
            description:
                "Opens an annotation .ocproj read-only and returns metadata, canvas/crop state, background style, and object summaries.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("projectPath")]),
                "properties": .object([
                    "projectPath": .object(["type": .string("string")])
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let projectRaw = try MCPArgumentHelpers.requireString(arguments, "projectPath")
        let projectURL = try policy.validateReadURL(
            projectRaw, parameter: "projectPath", allowedExtensions: [PathPolicy.projectExtension])
        let loaded = try ProjectStore.open(url: projectURL)
        let doc = loaded.document
        let extent = doc.contentExtent
        return .json(
            .object([
                "projectPath": .string(projectURL.path),
                "kind": .string(loaded.envelope.kind.rawValue),
                "formatVersion": .integer(Int64(loaded.envelope.formatVersion)),
                "appVersion": .string(loaded.envelope.appVersion),
                "baseWidth": .integer(Int64(doc.baseImage.width)),
                "baseHeight": .integer(Int64(doc.baseImage.height)),
                "contentExtent": .object([
                    "x": .number(Double(extent.origin.x)),
                    "y": .number(Double(extent.origin.y)),
                    "width": .number(Double(extent.size.width)),
                    "height": .number(Double(extent.size.height)),
                ]),
                "canvas": .object([
                    "x": .number(doc.canvas.cropRect.x),
                    "y": .number(doc.canvas.cropRect.y),
                    "width": .number(doc.canvas.cropRect.width),
                    "height": .number(doc.canvas.cropRect.height),
                    "expandFill": AnnotationJSON.color(doc.canvas.expandFill),
                ]),
                "background": StyleJSONParser.backgroundStyleToJSON(doc.background.style),
                "nextCounterNumber": .integer(Int64(doc.nextCounterNumber)),
                "objectCount": .integer(Int64(doc.objects.count)),
                "objects": .array(doc.objects.map(AnnotationJSON.objectSummary)),
            ]))
    }
}

public struct AnnotateImageTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "annotate_image",
            description:
                "Opens a local image or .ocproj, applies validated annotation ops (rectangle, filledRectangle, ellipse, arrow, line, pencil, highlighter, text, counter, spotlight, obscure, image, background with optional imagePath, crop, remove), and writes an exported image and/or .ocproj.",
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

        let opValues = arguments["operations"]?.arrayValue ?? []
        if arguments["operations"] != nil, arguments["operations"]?.arrayValue == nil {
            throw MCPProtocolError.invalidParams("operations must be an array")
        }
        let operations = try opValues.map { try AnnotationOpParser.parse($0, policy: policy) }

        var project = try AnnotationProjectLoader.load(from: inputURL)
        var document = project.document
        var createdObjectIDs: [String] = []
        for operation in operations {
            if let created = try operation.apply(to: &document) {
                createdObjectIDs.append(created.uuidString)
            }
        }
        project.document = document

        var result: [String: JSONRPCValue] = [
            "objectCount": .integer(Int64(document.objects.count)),
            "createdObjectIds": .array(createdObjectIDs.map(JSONRPCValue.string)),
        ]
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
    case image(
        assetName: String,
        asset: CGImage,
        rect: CodableRect?,
        cornerRadius: Double,
        opacity: Double,
        lockAspectRatio: Bool
    )
    case counter(
        center: CodablePoint, number: Int?, style: CounterStyleID, color: AnnotationColor, diameter: Double)
    case background(BackgroundState, asset: (name: String, image: CGImage)?)
    case crop(rect: CodableRect?, expandFill: AnnotationColor?)
    case remove(id: UUID)

    func apply(to document: inout AnnotationDocument) throws -> UUID? {
        switch self {
        case .object(let item):
            document.objects.append(item)
            document.revision += 1
            return item.id
        case .image(let assetName, let asset, let explicitRect, let cornerRadius, let opacity, let lockAspectRatio):
            guard document.imageAssets.count + 2 < ProjectPackageLayout.maxAssetCount else {
                throw OCError(
                    code: .projectCorrupt,
                    details: ["reason": "too-many-assets", "limit": String(ProjectPackageLayout.maxAssetCount)])
            }
            document.imageAssets[assetName] = asset
            let rect: CodableRect
            if let explicitRect {
                rect = explicitRect
            } else {
                let base = document.baseSize
                var size = CGSize(width: CGFloat(asset.width), height: CGFloat(asset.height))
                let longest = max(size.width, size.height, 1)
                let cap = max(max(base.width, base.height), 1)
                if longest > cap {
                    size = CGSize(width: size.width / longest * cap, height: size.height / longest * cap)
                }
                rect = CodableRect(
                    CGRect(
                        x: (base.width - size.width) / 2,
                        y: (base.height - size.height) / 2,
                        width: size.width,
                        height: size.height))
            }
            let id = UUID()
            let item = AnnotationObject.image(
                id: id,
                object: ImageObject(
                    assetName: assetName,
                    rect: rect,
                    cornerRadius: cornerRadius,
                    opacity: opacity,
                    lockAspectRatio: lockAspectRatio))
            document.objects.append(item)
            document.revision += 1
            return id
        case .counter(let center, let explicitNumber, let style, let color, let diameter):
            let number = explicitNumber ?? document.nextCounterNumber
            if number >= document.nextCounterNumber {
                document.nextCounterNumber = number + 1
            }
            let id = UUID()
            let item = AnnotationObject.counter(
                id: id,
                object: CounterObject(
                    number: number, center: center, style: style, color: color, diameter: diameter))
            document.objects.append(item)
            document.revision += 1
            return id
        case .background(let state, let asset):
            if let asset {
                guard document.imageAssets.count + 2 < ProjectPackageLayout.maxAssetCount else {
                    throw OCError(
                        code: .projectCorrupt,
                        details: ["reason": "too-many-assets", "limit": String(ProjectPackageLayout.maxAssetCount)])
                }
                document.imageAssets[asset.name] = asset.image
            }
            document.background = state
            document.revision += 1
            return nil
        case .crop(let rect, let expandFill):
            if let rect {
                document.canvas.cropRect = rect
            } else {
                document.canvas.cropRect = CodableRect(
                    CGRect(
                        origin: .zero,
                        size: CGSize(width: document.baseImage.width, height: document.baseImage.height)))
            }
            if let expandFill {
                document.canvas.expandFill = expandFill
            }
            document.revision += 1
            return nil
        case .remove(let targetID):
            guard let index = document.objects.firstIndex(where: { $0.id == targetID }) else {
                throw MCPProtocolError.invalidParams("No annotation object found with id: \(targetID.uuidString)")
            }
            document.objects.remove(at: index)
            document.revision += 1
            return nil
        }
    }
}

private enum AnnotationOpParser {
    static func parse(_ raw: JSONRPCValue, policy: PathPolicy) throws -> AnnotationOp {
        guard let dict = raw.objectValue, let type = dict["type"]?.stringValue else {
            throw MCPProtocolError.invalidParams("Each annotation op must be an object with string field 'type'")
        }
        switch type {
        case "rectangle", "filledRectangle", "ellipse":
            return try parseShape(type: type, dict: dict)
        case "arrow":
            return try parseArrow(dict)
        case "line":
            return try parseLine(dict)
        case "pencil":
            return try parsePencil(dict)
        case "highlighter":
            return try parseHighlighter(dict)
        case "text":
            return try parseText(dict)
        case "counter":
            return try parseCounter(dict)
        case "spotlight":
            return try parseSpotlight(dict)
        case "obscure":
            return try parseObscure(dict)
        case "image":
            return try parseImage(dict, policy: policy)
        case "background":
            var backgroundAsset: (name: String, image: CGImage)?
            let style = try StyleJSONParser.parseBackgroundStyle(dict) { rawPath in
                let url = try policy.validateReadURL(
                    rawPath, parameter: "background.imagePath", allowedExtensions: PathPolicy.imageExtensions)
                let loaded = try GuardedImageLoader.loadNormalizedPNG(from: url)
                let name = "\(ProjectPackageLayout.assetsDirectory)/background-\(UUID().uuidString.lowercased()).png"
                backgroundAsset = (name: name, image: loaded.image)
                return name
            }
            return .background(style.map(BackgroundState.styled) ?? .none, asset: backgroundAsset)
        case "crop":
            return try parseCrop(dict)
        case "remove":
            guard let rawID = dict["id"]?.stringValue, let uuid = UUID(uuidString: rawID) else {
                throw MCPProtocolError.invalidParams("remove op requires valid UUID string 'id'")
            }
            return .remove(id: uuid)
        default:
            throw MCPProtocolError.invalidParams("Unsupported annotation op type: \(type)")
        }
    }

    private static func parseImage(_ dict: [String: JSONRPCValue], policy: PathPolicy) throws -> AnnotationOp {
        guard let rawPath = dict["imagePath"]?.stringValue, !rawPath.isEmpty else {
            throw MCPProtocolError.invalidParams("image op requires non-empty string field 'imagePath'")
        }
        let imageURL = try policy.validateReadURL(
            rawPath, parameter: "imagePath", allowedExtensions: PathPolicy.imageExtensions)
        let loaded = try GuardedImageLoader.loadNormalizedPNG(from: imageURL)
        let assetName = "\(ProjectPackageLayout.assetsDirectory)/image-\(UUID().uuidString.lowercased()).png"
        let cornerRadius = try StyleJSONParser.optionalNonNegative(dict, "cornerRadius", default: 0)
        let opacity = try StyleJSONParser.optionalUnit(dict, "opacity", default: 1)
        let lockAspectRatio: Bool
        if let rawLock = dict["lockAspectRatio"] {
            guard let value = rawLock.boolValue else {
                throw MCPProtocolError.invalidParams("lockAspectRatio must be a boolean")
            }
            lockAspectRatio = value
        } else {
            lockAspectRatio = true
        }
        let rect: CodableRect?
        if dict["x"] != nil || dict["y"] != nil || dict["width"] != nil || dict["height"] != nil {
            let x = try StyleJSONParser.optionalFinite(dict, "x", default: 0)
            let y = try StyleJSONParser.optionalFinite(dict, "y", default: 0)
            let width = dict["width"]?.doubleValue ?? Double(loaded.image.width)
            let height = dict["height"]?.doubleValue ?? Double(loaded.image.height)
            guard width.isFinite, width >= 2, height.isFinite, height >= 2 else {
                throw MCPProtocolError.invalidParams("image width and height must be finite values >= 2")
            }
            rect = CodableRect(x: x, y: y, width: width, height: height)
        } else {
            rect = nil
        }
        return .image(
            assetName: assetName,
            asset: loaded.image,
            rect: rect,
            cornerRadius: cornerRadius,
            opacity: opacity,
            lockAspectRatio: lockAspectRatio)
    }

    private static func parseShape(type: String, dict: [String: JSONRPCValue]) throws -> AnnotationOp {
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
    }

    private static func parseArrow(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let start = try parsePoint(dict, xKey: "startX", yKey: "startY")
        let end = try parsePoint(dict, xKey: "endX", yKey: "endY")
        let control: CodablePoint?
        if dict["controlX"] != nil || dict["controlY"] != nil {
            control = try parsePoint(dict, xKey: "controlX", yKey: "controlY")
        } else {
            control = nil
        }
        let style: ArrowStyleID
        if let rawStyle = dict["style"] {
            guard let name = rawStyle.stringValue, let parsed = ArrowStyleID(rawValue: name) else {
                throw MCPProtocolError.invalidParams("Invalid arrow style")
            }
            style = parsed
        } else {
            style = .straight
        }
        let head: ArrowHead
        if let rawHead = dict["head"] {
            guard let name = rawHead.stringValue, let parsed = ArrowHead(rawValue: name) else {
                throw MCPProtocolError.invalidParams("Invalid arrow head")
            }
            head = parsed
        } else {
            head = .end
        }
        let color = try parseColor(dict["color"], defaultColor: .red)
        let lineWidth = dict["lineWidth"]?.doubleValue ?? 4
        guard lineWidth.isFinite, lineWidth > 0 else {
            throw MCPProtocolError.invalidParams("lineWidth must be positive")
        }
        return .object(
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: start, end: end, control: control, style: style, head: head,
                    color: color, lineWidth: lineWidth)))
    }

    private static func parseLine(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let start = try parsePoint(dict, xKey: "startX", yKey: "startY")
        let end = try parsePoint(dict, xKey: "endX", yKey: "endY")
        let color = try parseColor(dict["color"], defaultColor: .red)
        let lineWidth = dict["lineWidth"]?.doubleValue ?? 4
        guard lineWidth.isFinite, lineWidth > 0 else {
            throw MCPProtocolError.invalidParams("lineWidth must be positive")
        }
        return .object(
            .line(id: UUID(), object: LineObject(start: start, end: end, color: color, lineWidth: lineWidth)))
    }

    private static func parsePencil(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        guard let rawPoints = dict["points"]?.arrayValue, rawPoints.count >= 2 else {
            throw MCPProtocolError.invalidParams("pencil op requires points array with at least 2 entries")
        }
        let points: [CodablePoint] = try rawPoints.map { entry in
            guard let pointDict = entry.objectValue else {
                throw MCPProtocolError.invalidParams("Each pencil point must be an object with x and y")
            }
            return try parsePoint(pointDict, xKey: "x", yKey: "y")
        }
        let color = try parseColor(dict["color"], defaultColor: .red)
        let lineWidth = dict["lineWidth"]?.doubleValue ?? 3
        guard lineWidth.isFinite, lineWidth > 0 else {
            throw MCPProtocolError.invalidParams("lineWidth must be positive")
        }
        return .object(
            .pencil(id: UUID(), object: PencilObject(points: points, color: color, lineWidth: lineWidth)))
    }

    private static func parseHighlighter(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let rect = try parseRect(dict)
        let color = try parseColor(dict["color"], defaultColor: .yellow)
        let snapped: Bool
        if let rawSnapped = dict["snapped"] {
            guard let boolValue = rawSnapped.boolValue else {
                throw MCPProtocolError.invalidParams("highlighter.snapped must be a boolean")
            }
            snapped = boolValue
        } else {
            snapped = false
        }
        return .object(
            .highlighter(id: UUID(), object: HighlighterObject(rect: rect, color: color, snapped: snapped)))
    }

    private static func parseText(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        guard let text = dict["text"]?.stringValue, !text.isEmpty else {
            throw MCPProtocolError.invalidParams("text op requires non-empty string 'text'")
        }
        let rect = try parseRect(dict)
        let style: TextStyleID
        if let rawStyle = dict["style"] {
            guard let name = rawStyle.stringValue, let parsed = TextStyleID(rawValue: name) else {
                throw MCPProtocolError.invalidParams("Invalid text style")
            }
            style = parsed
        } else {
            style = .body
        }
        let fontSize = dict["fontSize"]?.doubleValue ?? 24
        guard fontSize.isFinite, fontSize > 0 else {
            throw MCPProtocolError.invalidParams("fontSize must be positive")
        }
        let color = try parseColor(dict["color"], defaultColor: .black)
        return .object(
            .text(
                id: UUID(),
                object: TextObject(text: text, frame: rect, style: style, fontSize: fontSize, color: color)))
    }

    private static func parseCounter(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let center = try parsePoint(dict, xKey: "x", yKey: "y")
        let explicitNumber: Int?
        if let rawNumber = dict["number"] {
            guard let parsed = rawNumber.intValue, parsed >= 1 else {
                throw MCPProtocolError.invalidParams("counter.number must be an integer >= 1")
            }
            explicitNumber = parsed
        } else {
            explicitNumber = nil
        }
        let style: CounterStyleID
        if let rawStyle = dict["style"] {
            guard let name = rawStyle.stringValue, let parsed = CounterStyleID(rawValue: name) else {
                throw MCPProtocolError.invalidParams("Invalid counter style")
            }
            style = parsed
        } else {
            style = .filledCircle
        }
        let color = try parseColor(dict["color"], defaultColor: .red)
        let diameter = dict["diameter"]?.doubleValue ?? 44
        guard diameter.isFinite, diameter > 0 else {
            throw MCPProtocolError.invalidParams("counter.diameter must be positive")
        }
        return .counter(center: center, number: explicitNumber, style: style, color: color, diameter: diameter)
    }

    private static func parseSpotlight(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let rect = try parseRect(dict)
        let cornerRadius = try StyleJSONParser.optionalNonNegative(dict, "cornerRadius", default: 12)
        let dimAlpha = try StyleJSONParser.optionalUnit(dict, "dimAlpha", default: 0.55)
        return .object(
            .spotlight(
                id: UUID(),
                object: SpotlightObject(rect: rect, cornerRadius: cornerRadius, dimAlpha: dimAlpha)))
    }

    private static func parseObscure(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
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
            .obscure(id: UUID(), object: ObscureObject(rect: rect, effect: effect, intensity: intensity, fill: fill)))
    }

    private static func parseCrop(_ dict: [String: JSONRPCValue]) throws -> AnnotationOp {
        let reset = dict["reset"]?.boolValue ?? false
        if dict["reset"] != nil, dict["reset"]?.boolValue == nil {
            throw MCPProtocolError.invalidParams("crop.reset must be a boolean")
        }
        let expandFill = try dict["expandFill"].map { try parseColor($0, defaultColor: .white) }
        if reset {
            return .crop(rect: nil, expandFill: expandFill)
        }
        return .crop(rect: try parseRect(dict), expandFill: expandFill)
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
        let parsed = try StyleJSONParser.parseRGBAColor(
            raw, defaultColor: (defaultColor.red, defaultColor.green, defaultColor.blue, defaultColor.alpha))
        return AnnotationColor(red: parsed.r, green: parsed.g, blue: parsed.b, alpha: parsed.a)
    }
}

private enum AnnotationJSON {
    static func color(_ value: AnnotationColor) -> JSONRPCValue {
        .object([
            "r": .number(value.red), "g": .number(value.green), "b": .number(value.blue), "a": .number(value.alpha),
        ])
    }

    static func rect(_ value: CodableRect) -> JSONRPCValue {
        .object([
            "x": .number(value.x), "y": .number(value.y),
            "width": .number(value.width), "height": .number(value.height),
        ])
    }

    static func objectSummary(_ object: AnnotationObject) -> JSONRPCValue {
        switch object {
        case .arrow(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("arrow"),
                "style": .string(item.style.rawValue), "head": .string(item.head.rawValue),
                "startX": .number(item.start.x), "startY": .number(item.start.y),
                "endX": .number(item.end.x), "endY": .number(item.end.y),
                "lineWidth": .number(item.lineWidth), "color": color(item.color),
            ])
        case .line(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("line"),
                "startX": .number(item.start.x), "startY": .number(item.start.y),
                "endX": .number(item.end.x), "endY": .number(item.end.y),
                "lineWidth": .number(item.lineWidth), "color": color(item.color),
            ])
        case .shape(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string(item.kind.rawValue),
                "rect": rect(item.rect), "lineWidth": .number(item.lineWidth), "color": color(item.color),
            ])
        case .pencil(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("pencil"),
                "pointCount": .integer(Int64(item.points.count)),
                "lineWidth": .number(item.lineWidth), "color": color(item.color),
            ])
        case .highlighter(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("highlighter"),
                "rect": rect(item.rect), "snapped": .bool(item.snapped), "color": color(item.color),
            ])
        case .text(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("text"),
                "text": .string(item.text), "style": .string(item.style.rawValue),
                "fontSize": .number(item.fontSize), "rect": rect(item.frame), "color": color(item.color),
            ])
        case .counter(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("counter"),
                "number": .integer(Int64(item.number)), "style": .string(item.style.rawValue),
                "x": .number(item.center.x), "y": .number(item.center.y),
                "diameter": .number(item.diameter), "color": color(item.color),
            ])
        case .spotlight(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("spotlight"),
                "rect": rect(item.rect), "cornerRadius": .number(item.cornerRadius),
                "dimAlpha": .number(item.dimAlpha),
            ])
        case .obscure(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("obscure"),
                "rect": rect(item.rect), "effect": .string(item.effect.rawValue),
                "intensity": .number(item.intensity), "color": color(item.fill),
            ])
        case .image(let id, let item):
            return .object([
                "id": .string(id.uuidString), "type": .string("image"),
                "assetName": .string(item.assetName), "rect": rect(item.rect),
                "cornerRadius": .number(item.cornerRadius),
            ])
        case .unknown(let id, let type, _):
            return .object(["id": .string(id.uuidString), "type": .string(type)])
        }
    }
}
