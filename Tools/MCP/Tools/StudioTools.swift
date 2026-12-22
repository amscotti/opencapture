import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCBackground
import OCCore
import OCExport
import OCRecording
import OCSettings
import OCStudio

public struct StudioListPresetsTool: MCPToolHandler {
    public init() {}

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_list_presets",
            description: "Lists built-in Studio export presets and BackgroundLibrary design IDs.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([:]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        _ = arguments
        let exportPresets: [JSONRPCValue] = StudioExportPreset.builtins.map { preset in
            .object([
                "id": .string(preset.id),
                "displayName": .string(preset.displayName),
                "width": .integer(Int64(preset.width)),
                "height": .integer(Int64(preset.height)),
                "codec": .string(preset.codec.rawValue),
                "frameRate": .integer(Int64(preset.frameRate.rawValue)),
                "includeAudio": .bool(preset.includeAudio),
            ])
        }
        let designs: [JSONRPCValue] = BackgroundLibrary.allDesigns.map { design in
            .object([
                "id": .string(design.id),
                "name": .string(design.name),
                "category": .string(design.category.rawValue),
            ])
        }
        return .json(
            .object([
                "exportPresets": .array(exportPresets),
                "backgroundDesigns": .array(designs),
            ]))
    }
}

public struct StudioCreateProjectTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_create_project",
            description: "Creates a self-contained Studio .ocproj package from a local movie file or .ocrec bundle.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("sourcePath"), .string("outputProjectPath")]),
                "properties": .object([
                    "sourcePath": .object(["type": .string("string")]),
                    "outputProjectPath": .object(["type": .string("string")]),
                    "overwrite": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let sourceRaw = try MCPArgumentHelpers.requireString(arguments, "sourcePath")
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputProjectPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let sourceURL = try policy.validateReadURL(
            sourceRaw, parameter: "sourcePath", allowedExtensions: PathPolicy.movieOrBundleExtensions)
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputProjectPath", allowedExtensions: [PathPolicy.projectExtension],
            overwrite: overwrite)
        if overwrite, FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let loaded: LoadedStudioProject
        if sourceURL.pathExtension.lowercased() == PathPolicy.bundleExtension {
            loaded = try await StudioStore.createFromBundle(bundleURL: sourceURL, packageURL: outputURL)
        } else {
            loaded = try await StudioStore.createFromImport(movieURL: sourceURL, packageURL: outputURL)
        }
        return .json(
            .object([
                "projectPath": .string(loaded.packageURL.path),
                "kind": .string(loaded.document.source.kind.rawValue),
                "width": .integer(Int64(loaded.document.source.width)),
                "height": .integer(Int64(loaded.document.source.height)),
                "durationSeconds": .number(loaded.document.source.duration),
                "frameRate": .number(loaded.document.source.frameRate),
            ]))
    }
}

public struct StudioInspectProjectTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_inspect_project",
            description:
                "Opens a Studio .ocproj read-only and returns source metadata, segments, zoom keys, callouts, cursor/click/key/camera/background/blur/audio decisions, and available export presets.",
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
        let loaded = try StudioStore.open(packageURL: projectURL)
        return .json(StudioJSON.projectSummary(loaded))
    }
}

public struct StudioUpdateProjectTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_update_project",
            description:
                "Applies validated partial edits to a Studio .ocproj (timelineOp cut/split/trim/setRate/resetSegments, zoom keys/clear/generateSmartZoom, calloutOp add/update/remove/clear, cursor, clicks, keys, camera, background with optional imagePath, blur, audio with optional speedMode) and saves atomically. Pass outputProjectPath to copy or overwrite: true to update in place.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("projectPath")]),
                "properties": .object([
                    "projectPath": .object(["type": .string("string")]),
                    "outputProjectPath": .object(["type": .string("string")]),
                    "overwrite": .object(["type": .string("boolean")]),
                    "timelineOp": .object(["type": .string("object")]),
                    "zoom": .object(["type": .string("object")]),
                    "calloutOp": .object(["type": .string("object")]),
                    "cursor": .object(["type": .string("object")]),
                    "clicks": .object(["type": .string("object")]),
                    "keys": .object(["type": .string("object")]),
                    "camera": .object(["type": .string("object")]),
                    "background": .object(["type": .string("object")]),
                    "blur": .object(["type": .string("object")]),
                    "audio": .object(["type": .string("object")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let projectRaw = try MCPArgumentHelpers.requireString(arguments, "projectPath")
        let outputRaw = try MCPArgumentHelpers.optionalString(arguments, "outputProjectPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let sourceURL = try policy.validateReadURL(
            projectRaw, parameter: "projectPath", allowedExtensions: [PathPolicy.projectExtension])
        let destinationURL: URL
        let inPlace: Bool
        if let outputRaw {
            destinationURL = try policy.validateWriteURL(
                outputRaw, parameter: "outputProjectPath", allowedExtensions: [PathPolicy.projectExtension],
                overwrite: overwrite)
            inPlace = destinationURL.path == sourceURL.path
        } else {
            destinationURL = try policy.validateWriteURL(
                projectRaw, parameter: "projectPath", allowedExtensions: [PathPolicy.projectExtension],
                overwrite: overwrite)
            inPlace = true
        }

        let loaded = try StudioStore.open(packageURL: sourceURL)
        let journal = try loaded.loadJournal()
        var document = loaded.document

        var pendingAssets: [String: Data] = [:]
        try StudioPatchApplier.apply(
            arguments: arguments,
            to: &document,
            journal: journal,
            policy: policy,
            pendingAssets: &pendingAssets)

        if !inPlace {
            let fileManager = FileManager.default
            if overwrite, fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.createDirectory(
                at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        }
        let saved = try StudioStore.save(
            document: document,
            packageURL: destinationURL,
            appVersion: MCPServer.serverVersion,
            pendingAssets: pendingAssets)
        return .json(StudioJSON.projectSummary(saved))
    }
}

public struct StudioRenderFrameTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_render_frame",
            description:
                "Renders one timeline frame from a Studio .ocproj through StudioRenderGraph to a local image file.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("projectPath"), .string("timelineSeconds"), .string("outputPath")]),
                "properties": .object([
                    "projectPath": .object(["type": .string("string")]),
                    "timelineSeconds": .object(["type": .string("number")]),
                    "outputPath": .object(["type": .string("string")]),
                    "postScale": .object(["type": .string("number")]),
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
        let projectRaw = try MCPArgumentHelpers.requireString(arguments, "projectPath")
        let timelineSeconds = try MCPArgumentHelpers.requireDouble(arguments, "timelineSeconds")
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let format = try ImageIOHelpers.parseFormat(try MCPArgumentHelpers.optionalString(arguments, "format"))
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let quality = try ImageIOHelpers.validateQuality(try MCPArgumentHelpers.optionalDouble(arguments, "quality"))
        let postScale = try MCPArgumentHelpers.optionalDouble(arguments, "postScale")
        if let postScale {
            guard postScale > 0, postScale <= 1 else {
                throw MCPProtocolError.invalidParams("postScale must be in (0, 1]")
            }
        }
        guard timelineSeconds >= 0 else {
            throw MCPProtocolError.invalidParams("timelineSeconds must be non-negative")
        }

        let projectURL = try policy.validateReadURL(
            projectRaw, parameter: "projectPath", allowedExtensions: [PathPolicy.projectExtension])
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: overwrite)

        let loaded = try StudioStore.open(packageURL: projectURL)
        let journal = try loaded.loadJournal()
        guard let sourceTime = StudioTimeMap.sourceTime(at: timelineSeconds, segments: loaded.document.segments) else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "timeline-out-of-range"])
        }
        let screenURL = loaded.sourceURL(name: loaded.document.source.files.screen)
        let screenImage = try await Self.extractFrame(from: screenURL, at: sourceTime)
        var cameraImage: CGImage?
        if let cameraName = loaded.document.source.files.camera {
            let cameraURL = loaded.sourceURL(name: cameraName)
            cameraImage = try? await Self.extractFrame(from: cameraURL, at: sourceTime)
        }
        let capturedScreen = screenImage
        let capturedCamera = cameraImage
        let backgroundAssets = try loaded.loadBackgroundAssets()
        let inputs = StudioFrameInputs(
            document: loaded.document,
            timelineTime: timelineSeconds,
            journal: journal,
            screenFrame: { _ in capturedScreen },
            cameraFrame: { _ in capturedCamera },
            proxyScale: 1,
            backgroundAssets: backgroundAssets)
        let rendered: CGImage?
        if let postScale {
            rendered = StudioRenderGraph.renderFull(inputs, postScale: postScale)
        } else {
            rendered = StudioRenderGraph.render(inputs)
        }
        guard let image = rendered else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "render-nil"])
        }
        let encoded = try ImageIOHelpers.encodeAndWrite(
            image, to: outputURL, format: format, quality: quality, overwrite: overwrite)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "timelineSeconds": .number(timelineSeconds),
                "pixelWidth": .integer(Int64(encoded.pixelWidth)),
                "pixelHeight": .integer(Int64(encoded.pixelHeight)),
                "byteCount": .integer(Int64(encoded.byteCount)),
            ]))
    }

    private static func extractFrame(from movieURL: URL, at seconds: Double) async throws -> CGImage {
        let asset = AVURLAsset(url: movieURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        do {
            let result = try await generator.image(at: target)
            return result.image
        } catch {
            throw OCError(code: .studioRenderFailed, details: ["reason": "frame-extract-failed"])
        }
    }
}

public struct StudioExportVideoTool: MCPToolHandler {
    private let policy: PathPolicy
    private let logger: MCPLogger

    public init(policy: PathPolicy, logger: MCPLogger = MCPLogger()) {
        self.policy = policy
        self.logger = logger
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_export_video",
            description: "Exports a Studio .ocproj to an MP4 file using StudioRenderer.",
            inputSchema: .object([
                "type": .string("object"),
                "required": .array([.string("projectPath"), .string("outputPath")]),
                "properties": .object([
                    "projectPath": .object(["type": .string("string")]),
                    "outputPath": .object(["type": .string("string")]),
                    "presetId": .object([
                        "type": .string("string"),
                        "enum": .array(StudioExportPreset.builtins.map { .string($0.id) }),
                    ]),
                    "overwrite": .object(["type": .string("boolean")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let projectRaw = try MCPArgumentHelpers.requireString(arguments, "projectPath")
        let outputRaw = try MCPArgumentHelpers.requireString(arguments, "outputPath")
        let overwrite = try MCPArgumentHelpers.optionalBool(arguments, "overwrite")
        let presetId = try MCPArgumentHelpers.optionalString(arguments, "presetId")
        let preset: StudioExportPreset
        if let presetId {
            guard let resolved = StudioExportPreset.builtin(id: presetId) else {
                throw MCPProtocolError.invalidParams("Unknown presetId: \(presetId)")
            }
            preset = resolved
        } else {
            preset = .sourceSize
        }

        let projectURL = try policy.validateReadURL(
            projectRaw, parameter: "projectPath", allowedExtensions: [PathPolicy.projectExtension])
        let outputURL = try policy.validateWriteURL(
            outputRaw, parameter: "outputPath", allowedExtensions: ["mp4"], overwrite: overwrite)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let revision = try StudioExportRevision.capture(packageURL: projectURL)
        let logger = self.logger
        try await StudioRenderer.export(
            revision: revision,
            preset: preset,
            outputURL: outputURL,
            progress: { fraction in
                if fraction == 0 || fraction >= 1 {
                    logger.note("tool=studio_export_video progress=\(String(format: "%.2f", fraction))")
                }
            })
        let probed = try? await MovieProbe.probe(url: outputURL)
        let fallbackDuration = StudioTimeMap.duration(segments: StudioTimeMap.normalized(revision.document.segments))
        let fallbackCanvas = StudioExportSizing.canvasSize(
            preset: preset, sourceWidth: revision.document.source.width, sourceHeight: revision.document.source.height)
        let fallbackBytes =
            ((try? FileManager.default.attributesOfItem(atPath: outputURL.path))?[.size] as? Int64) ?? 0
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "presetId": .string(preset.id),
                "durationSeconds": .number(probed?.durationSeconds ?? fallbackDuration),
                "width": .integer(Int64(probed?.pixelWidth ?? fallbackCanvas.0)),
                "height": .integer(Int64(probed?.pixelHeight ?? fallbackCanvas.1)),
                "byteCount": .integer(probed.map { Int64($0.byteCount) } ?? fallbackBytes),
            ]))
    }
}

private enum StudioPatchApplier {
    static func apply(
        arguments: [String: JSONRPCValue],
        to document: inout StudioProjectDocument,
        journal: EventJournal,
        policy: PathPolicy,
        pendingAssets: inout [String: Data]
    ) throws {
        if let rawTimeline = arguments["timelineOp"] {
            try applyTimelineOp(rawTimeline, to: &document)
        }
        if let rawZoom = arguments["zoom"] {
            try applyZoom(rawZoom, to: &document, journal: journal)
        }
        if let rawCallout = arguments["calloutOp"] {
            try applyCalloutOp(rawCallout, to: &document)
        }
        if let rawCursor = arguments["cursor"] {
            try applyCursor(rawCursor, to: &document)
        }
        if let rawClicks = arguments["clicks"] {
            try applyClicks(rawClicks, to: &document)
        }
        if let rawKeys = arguments["keys"] {
            try applyKeys(rawKeys, to: &document)
        }
        if let rawCamera = arguments["camera"] {
            try applyCamera(rawCamera, to: &document)
        }
        if let rawBackground = arguments["background"] {
            guard let bgDict = rawBackground.objectValue else {
                throw MCPProtocolError.invalidParams("background must be an object")
            }
            var loadedAsset: (name: String, data: Data)?
            document.background.style = try StyleJSONParser.parseBackgroundStyle(bgDict) { rawPath in
                let url = try policy.validateReadURL(
                    rawPath, parameter: "background.imagePath", allowedExtensions: PathPolicy.imageExtensions)
                let loaded = try StudioStore.loadBackgroundAsset(from: url)
                let name = "\(StudioPackageLayout.assetsDirectory)/background-\(UUID().uuidString.lowercased()).png"
                loadedAsset = (name: name, data: loaded.pngData)
                return name
            }
            if let loadedAsset {
                pendingAssets[loadedAsset.name] = loadedAsset.data
            }
        }
        if let rawBlur = arguments["blur"] {
            try applyBlur(rawBlur, to: &document)
        }
        if let rawAudio = arguments["audio"] {
            try applyAudio(rawAudio, to: &document)
        }
    }

    private static func applyTimelineOp(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue, let op = dict["op"]?.stringValue else {
            throw MCPProtocolError.invalidParams("timelineOp must be an object with string field 'op'")
        }
        let maxDuration = max(document.source.duration, 0)
        switch op {
        case "cut":
            guard
                let start = dict["start"]?.doubleValue, start.isFinite, start >= 0,
                let end = dict["end"]?.doubleValue, end.isFinite, end > start
            else {
                throw MCPProtocolError.invalidParams("timelineOp cut requires finite 0 <= start < end")
            }
            let updated = StudioTimeMap.cut(document.segments, range: start..<end)
            guard !updated.isEmpty else {
                throw MCPProtocolError.invalidParams("cut would leave an empty timeline")
            }
            document.segments = updated
        case "split":
            guard let at = dict["at"]?.doubleValue, at.isFinite, at >= 0 else {
                throw MCPProtocolError.invalidParams("timelineOp split requires finite 'at' >= 0")
            }
            guard let updated = StudioTimeMap.split(document.segments, at: at) else {
                throw MCPProtocolError.invalidParams("split time \(at) is outside all kept segments")
            }
            document.segments = updated
        case "trim":
            guard
                let idString = dict["segmentId"]?.stringValue,
                let id = UUID(uuidString: idString),
                let edgeRaw = dict["edge"]?.stringValue,
                let to = dict["to"]?.doubleValue, to.isFinite, to >= 0
            else {
                throw MCPProtocolError.invalidParams(
                    "timelineOp trim requires UUID segmentId, edge ('start'|'end'), and finite 'to' >= 0")
            }
            let edge: StudioTimeMap.TrimEdge
            switch edgeRaw {
            case "start": edge = .start
            case "end": edge = .end
            default: throw MCPProtocolError.invalidParams("timelineOp trim edge must be 'start' or 'end'")
            }
            guard
                let updated = StudioTimeMap.trim(
                    document.segments, id: id, edge: edge, to: to, minDuration: 0.05, maxDuration: maxDuration)
            else {
                throw MCPProtocolError.invalidParams("Unknown segmentId: \(idString)")
            }
            document.segments = updated
        case "setRate":
            guard
                let idString = dict["segmentId"]?.stringValue,
                let id = UUID(uuidString: idString),
                let rate = dict["rate"]?.doubleValue,
                rate.isFinite,
                rate >= StudioSegment.minRate,
                rate <= StudioSegment.maxRate
            else {
                throw MCPProtocolError.invalidParams(
                    "timelineOp setRate requires UUID segmentId and finite rate in \(StudioSegment.minRate)...\(StudioSegment.maxRate)"
                )
            }
            guard let updated = StudioTimeMap.setRate(document.segments, id: id, rate: rate) else {
                throw MCPProtocolError.invalidParams("Unknown segmentId: \(idString)")
            }
            if !document.zoom.keys.isEmpty {
                document.zoom.keys = StudioTimeMap.remapZoomKeys(
                    document.zoom.keys, from: document.segments, to: updated)
            }
            document.segments = updated
        case "resetSegments":
            document.segments = [StudioSegment(sourceStart: 0, sourceEnd: maxDuration)]
        default:
            throw MCPProtocolError.invalidParams("Unsupported timelineOp: \(op)")
        }
    }

    private static func applyZoom(
        _ raw: JSONRPCValue, to document: inout StudioProjectDocument, journal: EventJournal
    ) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("zoom must be an object")
        }
        if dict["clear"]?.boolValue == true {
            document.zoom = StudioZoomTrack(keys: [])
            return
        }
        if let rawKeys = dict["keys"] {
            guard let keyArray = rawKeys.arrayValue else {
                throw MCPProtocolError.invalidParams("zoom.keys must be an array")
            }
            var parsedKeys: [StudioZoomKey] = []
            for item in keyArray {
                guard
                    let k = item.objectValue,
                    let time = k["time"]?.doubleValue, time.isFinite, time >= 0,
                    let centerX = k["centerX"]?.doubleValue, (0...1).contains(centerX),
                    let centerY = k["centerY"]?.doubleValue, (0...1).contains(centerY),
                    let scale = k["scale"]?.doubleValue, scale.isFinite, scale >= 1
                else {
                    throw MCPProtocolError.invalidParams(
                        "Each zoom key requires time>=0, centerX/centerY in 0...1, scale>=1")
                }
                let originRaw = k["origin"]?.stringValue ?? "manual"
                guard let origin = ZoomKeyOrigin(rawValue: originRaw) else {
                    throw MCPProtocolError.invalidParams("Invalid zoom key origin: \(originRaw)")
                }
                parsedKeys.append(
                    StudioZoomKey(time: time, centerX: centerX, centerY: centerY, scale: scale, origin: origin))
            }
            document.zoom = StudioZoomTrack(keys: parsedKeys.sorted { $0.time < $1.time })
            return
        }
        if let rawSmart = dict["generateSmartZoom"] {
            let smartDict = rawSmart.objectValue ?? [:]
            if case .bool(false) = rawSmart { return }
            let config = SmartZoomConfig(
                triggerOnClicks: smartDict["triggerOnClicks"]?.boolValue ?? true,
                triggerOnDwell: smartDict["triggerOnDwell"]?.boolValue ?? true,
                dwellSeconds: try StyleJSONParser.optionalNonNegative(smartDict, "dwellSeconds", default: 0.8),
                dwellRadius: try StyleJSONParser.optionalNonNegative(smartDict, "dwellRadius", default: 60),
                mergeGapSeconds: try StyleJSONParser.optionalNonNegative(smartDict, "mergeGapSeconds", default: 0.6),
                holdSeconds: try StyleJSONParser.optionalNonNegative(smartDict, "holdSeconds", default: 0.5),
                easeSeconds: try StyleJSONParser.optionalNonNegative(smartDict, "easeSeconds", default: 0.35),
                maxScale: max(1, try StyleJSONParser.optionalNonNegative(smartDict, "maxScale", default: 2.5)),
                clickScale: max(1, try StyleJSONParser.optionalNonNegative(smartDict, "clickScale", default: 2)),
                dwellScale: max(1, try StyleJSONParser.optionalNonNegative(smartDict, "dwellScale", default: 1.6)))
            let mapped = SmartZoomGenerator.mapEvents(journal.events, segments: document.segments)
            let duration = StudioTimeMap.duration(segments: StudioTimeMap.normalized(document.segments))
            let generated = SmartZoomGenerator.generate(
                events: mapped, duration: duration,
                sourceWidth: Double(document.source.width),
                sourceHeight: Double(document.source.height),
                config: config)
            document.zoom = StudioZoomTrack(keys: generated)
            return
        }
        throw MCPProtocolError.invalidParams("zoom requires one of: clear, keys, generateSmartZoom")
    }

    private static func applyCursor(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("cursor must be an object")
        }
        if let rawMode = dict["mode"] {
            guard let name = rawMode.stringValue, let mode = RecordingCursorMode(rawValue: name) else {
                throw MCPProtocolError.invalidParams("cursor.mode must be 'show' or 'hide'")
            }
            document.cursor.mode = mode
        }
        if let rawScale = dict["scale"] {
            guard let scale = rawScale.doubleValue, scale.isFinite, scale > 0 else {
                throw MCPProtocolError.invalidParams("cursor.scale must be positive")
            }
            document.cursor.scale = scale
        }
        if dict["smoothing"] != nil {
            document.cursor.smoothing = try StyleJSONParser.optionalUnit(dict, "smoothing", default: 0)
        }
        if let rawHighlight = dict["highlight"] {
            if case .null = rawHighlight {
                document.cursor.highlight = nil
            } else if let h = rawHighlight.objectValue {
                let wantsHighlight: Bool
                if let enabled = h["enabled"] {
                    guard let flag = enabled.boolValue else {
                        throw MCPProtocolError.invalidParams("cursor.highlight.enabled must be a boolean")
                    }
                    wantsHighlight = flag
                } else {
                    wantsHighlight = true
                }
                if !wantsHighlight {
                    document.cursor.highlight = nil
                } else {
                    let color = try StyleJSONParser.parseRGBAColor(h["color"], defaultColor: (0.18, 0.42, 1, 1))
                    let radius = try StyleJSONParser.optionalNonNegative(h, "radius", default: 22)
                    let lineWidth = try StyleJSONParser.optionalNonNegative(h, "lineWidth", default: 3)
                    document.cursor.highlight = CursorHighlight(
                        red: color.r, green: color.g, blue: color.b, radius: radius, lineWidth: lineWidth)
                }
            } else {
                throw MCPProtocolError.invalidParams("cursor.highlight must be an object or null")
            }
        }
    }

    private static func applyClicks(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("clicks must be an object")
        }
        if let rawEnabled = dict["enabled"] {
            guard let enabled = rawEnabled.boolValue else {
                throw MCPProtocolError.invalidParams("clicks.enabled must be a boolean")
            }
            document.clicks.enabled = enabled
        }
        if let rawStyle = dict["style"] {
            guard let s = rawStyle.objectValue else {
                throw MCPProtocolError.invalidParams("clicks.style must be an object")
            }
            let color = try StyleJSONParser.parseRGBAColor(s["color"], defaultColor: (0.18, 0.42, 1, 1))
            let diameter = try StyleJSONParser.optionalNonNegative(s, "diameter", default: 44)
            let filled = s["filled"]?.boolValue ?? document.clicks.style.filled
            let animate = s["animate"]?.boolValue ?? document.clicks.style.animate
            document.clicks.style = ClickVisualizationStyle(
                red: color.r, green: color.g, blue: color.b, diameter: diameter, filled: filled, animate: animate)
        }
    }

    private static func applyKeys(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("keys must be an object")
        }
        if let rawVisible = dict["visible"] {
            guard let visible = rawVisible.boolValue else {
                throw MCPProtocolError.invalidParams("keys.visible must be a boolean")
            }
            document.keys.visible = visible
        }
        if let rawShortcutsOnly = dict["shortcutsOnly"] {
            guard let shortcutsOnly = rawShortcutsOnly.boolValue else {
                throw MCPProtocolError.invalidParams("keys.shortcutsOnly must be a boolean")
            }
            document.keys.shortcutsOnly = shortcutsOnly
        }
    }

    private static func applyCamera(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard document.source.files.camera != nil else {
            throw MCPProtocolError.invalidParams("Project has no camera track")
        }
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("camera must be an object")
        }
        var camera = document.camera ?? CameraEditDecision()
        if let rawShape = dict["shape"] {
            guard let name = rawShape.stringValue, let shape = CameraBubbleShape(rawValue: name) else {
                throw MCPProtocolError.invalidParams("camera.shape must be circle, square, or rectangle")
            }
            camera.shape = shape
        }
        if let rawRect = dict["rect"] {
            guard
                let r = rawRect.objectValue,
                let x = r["x"]?.doubleValue, (0...1).contains(x),
                let y = r["y"]?.doubleValue, (0...1).contains(y),
                let w = r["width"]?.doubleValue, w > 0, w <= 1,
                let h = r["height"]?.doubleValue, h > 0, h <= 1
            else {
                throw MCPProtocolError.invalidParams("camera.rect requires x/y in 0...1 and width/height in (0, 1]")
            }
            camera.rect = NormalizedRect(x: x, y: y, width: w, height: h)
        }
        if let mirrored = dict["mirrored"]?.boolValue { camera.mirrored = mirrored }
        if let fullscreen = dict["fullscreen"]?.boolValue { camera.fullscreen = fullscreen }
        if let visible = dict["visible"]?.boolValue { camera.visible = visible }
        document.camera = camera
    }

    private static func applyBlur(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("blur must be an object")
        }
        let intensity = try StyleJSONParser.optionalUnit(dict, "intensity", default: document.blur.intensity)
        let shutterAngle = try StyleJSONParser.optionalFinite(dict, "shutterAngle", default: document.blur.shutterAngle)
        guard (0...720).contains(shutterAngle) else {
            throw MCPProtocolError.invalidParams("blur.shutterAngle must be in 0...720")
        }
        let maxSamples = dict["maxSamples"]?.intValue ?? document.blur.maxSamples
        guard (1...MotionBlurSettings.maxSamplesBound).contains(maxSamples) else {
            throw MCPProtocolError.invalidParams("blur.maxSamples must be in 1...\(MotionBlurSettings.maxSamplesBound)")
        }
        document.blur = MotionBlurSettings(intensity: intensity, shutterAngle: shutterAngle, maxSamples: maxSamples)
    }

    private static func applyAudio(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue else {
            throw MCPProtocolError.invalidParams("audio must be an object")
        }
        if let micMuted = dict["micMuted"]?.boolValue { document.audio.micMuted = micMuted }
        if dict["micGain"] != nil {
            document.audio.micGain = try StyleJSONParser.optionalNonNegative(
                dict, "micGain", default: document.audio.micGain)
        }
        if let systemMuted = dict["systemMuted"]?.boolValue { document.audio.systemMuted = systemMuted }
        if dict["systemGain"] != nil {
            document.audio.systemGain = try StyleJSONParser.optionalNonNegative(
                dict, "systemGain", default: document.audio.systemGain)
        }
        if let mixedMuted = dict["mixedMuted"]?.boolValue { document.audio.mixedMuted = mixedMuted }
        if dict["mixedGain"] != nil {
            document.audio.mixedGain = try StyleJSONParser.optionalNonNegative(
                dict, "mixedGain", default: document.audio.mixedGain)
        }
        if let mono = dict["mono"]?.boolValue { document.audio.mono = mono }
        if let rawSpeedMode = dict["speedMode"] {
            guard let modeString = rawSpeedMode.stringValue,
                let mode = StudioAudioSpeedMode(rawValue: modeString)
            else {
                throw MCPProtocolError.invalidParams("audio.speedMode must be 'timePitch' or 'mute'")
            }
            document.audio.speedMode = mode
        }
    }

    private static func applyCalloutOp(_ raw: JSONRPCValue, to document: inout StudioProjectDocument) throws {
        guard let dict = raw.objectValue, let op = dict["op"]?.stringValue else {
            throw MCPProtocolError.invalidParams("calloutOp must be an object with string field 'op'")
        }
        switch op {
        case "clear":
            document.callouts = []
        case "remove":
            guard let idString = dict["id"]?.stringValue, let id = UUID(uuidString: idString) else {
                throw MCPProtocolError.invalidParams("calloutOp remove requires UUID field 'id'")
            }
            guard document.callouts.contains(where: { $0.id == id }) else {
                throw MCPProtocolError.invalidParams("Unknown callout id: \(idString)")
            }
            document.callouts.removeAll { $0.id == id }
        case "add":
            let callout = try parseNewCallout(dict)
            document.callouts.append(callout)
            sortCallouts(&document.callouts)
        case "update":
            guard let idString = dict["id"]?.stringValue, let id = UUID(uuidString: idString) else {
                throw MCPProtocolError.invalidParams("calloutOp update requires UUID field 'id'")
            }
            guard let index = document.callouts.firstIndex(where: { $0.id == id }) else {
                throw MCPProtocolError.invalidParams("Unknown callout id: \(idString)")
            }
            document.callouts[index] = try applyCalloutPatch(dict, to: document.callouts[index])
            sortCallouts(&document.callouts)
        default:
            throw MCPProtocolError.invalidParams("Unsupported calloutOp: \(op)")
        }
    }

    private static func parseNewCallout(_ dict: [String: JSONRPCValue]) throws -> StudioCallout {
        guard let kindRaw = dict["kind"]?.stringValue, let kind = StudioCalloutKind(rawValue: kindRaw) else {
            throw MCPProtocolError.invalidParams("calloutOp add requires kind ('text'|'arrow'|'box')")
        }
        let id: UUID
        if let idString = dict["id"]?.stringValue {
            guard let parsed = UUID(uuidString: idString) else {
                throw MCPProtocolError.invalidParams("calloutOp add 'id' must be a valid UUID")
            }
            id = parsed
        } else {
            id = UUID()
        }
        guard let startTime = dict["startTime"]?.doubleValue, startTime.isFinite, startTime >= 0 else {
            throw MCPProtocolError.invalidParams("calloutOp add requires finite startTime >= 0")
        }
        guard let endTime = dict["endTime"]?.doubleValue, endTime.isFinite, endTime >= startTime else {
            throw MCPProtocolError.invalidParams("calloutOp add requires finite endTime >= startTime")
        }
        let base = StudioCallout(id: id, kind: kind, startTime: startTime, endTime: endTime)
        return try applyCalloutPatch(dict, to: base)
    }

    private static func applyCalloutPatch(
        _ dict: [String: JSONRPCValue], to existing: StudioCallout
    ) throws -> StudioCallout {
        var next = existing
        if let rawKind = dict["kind"] {
            guard let kindRaw = rawKind.stringValue, let kind = StudioCalloutKind(rawValue: kindRaw) else {
                throw MCPProtocolError.invalidParams("callout kind must be 'text', 'arrow', or 'box'")
            }
            next.kind = kind
        }
        if let rawStart = dict["startTime"] {
            guard let start = rawStart.doubleValue, start.isFinite, start >= 0 else {
                throw MCPProtocolError.invalidParams("callout startTime must be finite and >= 0")
            }
            next.startTime = start
        }
        if let rawEnd = dict["endTime"] {
            guard let end = rawEnd.doubleValue, end.isFinite, end >= next.startTime else {
                throw MCPProtocolError.invalidParams("callout endTime must be finite and >= startTime")
            }
            next.endTime = end
        } else if next.endTime < next.startTime {
            next.endTime = next.startTime
        }
        if let rawFade = dict["fadeDuration"] {
            guard let fade = rawFade.doubleValue, fade.isFinite, fade >= 0 else {
                throw MCPProtocolError.invalidParams("callout fadeDuration must be finite and >= 0")
            }
            next.fadeDuration = fade
        }
        if let rawColor = dict["color"] {
            let rgba = try StyleJSONParser.parseRGBAColor(rawColor, defaultColor: (0.95, 0.26, 0.22, 1))
            next.color = StudioCalloutColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        }
        if let rawText = dict["text"] {
            guard let text = rawText.stringValue else {
                throw MCPProtocolError.invalidParams("callout text must be a string")
            }
            next.text = text
        }
        if let rawFontSize = dict["fontSize"] {
            guard let fontSize = rawFontSize.doubleValue, fontSize.isFinite, (10...96).contains(fontSize) else {
                throw MCPProtocolError.invalidParams("callout fontSize must be in 10...96")
            }
            next.fontSize = fontSize
        }
        if let rawStroke = dict["strokeWidth"] {
            guard let stroke = rawStroke.doubleValue, stroke.isFinite, (1...24).contains(stroke) else {
                throw MCPProtocolError.invalidParams("callout strokeWidth must be in 1...24")
            }
            next.strokeWidth = stroke
        }
        if let rawBG = dict["backgroundOpacity"] {
            guard let opacity = rawBG.doubleValue, opacity.isFinite, (0...1).contains(opacity) else {
                throw MCPProtocolError.invalidParams("callout backgroundOpacity must be in 0...1")
            }
            next.backgroundOpacity = opacity
        }
        for (key, assign) in [
            ("anchorX", \StudioCallout.anchorX),
            ("anchorY", \StudioCallout.anchorY),
            ("startX", \StudioCallout.startX),
            ("startY", \StudioCallout.startY),
            ("endX", \StudioCallout.endX),
            ("endY", \StudioCallout.endY),
        ] {
            if let rawVal = dict[key] {
                guard let value = rawVal.doubleValue, value.isFinite, (0...1).contains(value) else {
                    throw MCPProtocolError.invalidParams("callout \(key) must be in 0...1")
                }
                next[keyPath: assign] = value
            }
        }
        if let rawCurved = dict["curved"] {
            guard let curved = rawCurved.boolValue else {
                throw MCPProtocolError.invalidParams("callout curved must be a boolean")
            }
            next.curved = curved
        }
        if let rawRadius = dict["cornerRadius"] {
            guard let radius = rawRadius.doubleValue, radius.isFinite, (0...48).contains(radius) else {
                throw MCPProtocolError.invalidParams("callout cornerRadius must be in 0...48")
            }
            next.cornerRadius = radius
        }
        return next
    }

    private static func sortCallouts(_ callouts: inout [StudioCallout]) {
        callouts.sort { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

private enum StudioJSON {
    static func projectSummary(_ loaded: LoadedStudioProject) -> JSONRPCValue {
        let doc = loaded.document
        let segments = StudioTimeMap.normalized(doc.segments)
        let segJSON: [JSONRPCValue] = segments.map { segment in
            .object([
                "id": .string(segment.id.uuidString),
                "sourceStart": .number(segment.sourceStart),
                "sourceEnd": .number(segment.sourceEnd),
                "rate": .number(segment.rate),
                "duration": .number(segment.duration),
            ])
        }
        let zoomKeys: [JSONRPCValue] = doc.zoom.keys.map { key in
            .object([
                "id": .string(key.id.uuidString),
                "time": .number(key.time),
                "centerX": .number(key.centerX),
                "centerY": .number(key.centerY),
                "scale": .number(key.scale),
                "origin": .string(key.origin.rawValue),
            ])
        }
        let calloutsJSON: [JSONRPCValue] = doc.callouts.map { callout in
            .object([
                "id": .string(callout.id.uuidString),
                "kind": .string(callout.kind.rawValue),
                "startTime": .number(callout.startTime),
                "endTime": .number(callout.endTime),
                "fadeDuration": .number(callout.fadeDuration),
                "color": .object([
                    "r": .number(callout.color.red),
                    "g": .number(callout.color.green),
                    "b": .number(callout.color.blue),
                    "a": .number(callout.color.alpha),
                ]),
                "text": .string(callout.text),
                "fontSize": .number(callout.fontSize),
                "strokeWidth": .number(callout.strokeWidth),
                "backgroundOpacity": .number(callout.backgroundOpacity),
                "anchorX": .number(callout.anchorX),
                "anchorY": .number(callout.anchorY),
                "startX": .number(callout.startX),
                "startY": .number(callout.startY),
                "endX": .number(callout.endX),
                "endY": .number(callout.endY),
                "curved": .bool(callout.curved),
                "cornerRadius": .number(callout.cornerRadius),
            ])
        }
        var cursorObj: [String: JSONRPCValue] = [
            "mode": .string(doc.cursor.mode.rawValue),
            "scale": .number(doc.cursor.scale),
            "smoothing": .number(doc.cursor.smoothing),
        ]
        if let h = doc.cursor.highlight {
            cursorObj["highlight"] = .object([
                "color": .object(["r": .number(h.red), "g": .number(h.green), "b": .number(h.blue)]),
                "radius": .number(h.radius),
                "lineWidth": .number(h.lineWidth),
            ])
        }
        let cameraJSON: JSONRPCValue
        if let c = doc.camera {
            cameraJSON = .object([
                "shape": .string(c.shape.rawValue),
                "rect": .object([
                    "x": .number(c.rect.x), "y": .number(c.rect.y),
                    "width": .number(c.rect.width), "height": .number(c.rect.height),
                ]),
                "mirrored": .bool(c.mirrored),
                "fullscreen": .bool(c.fullscreen),
                "visible": .bool(c.visible),
            ])
        } else {
            cameraJSON = .null
        }
        return .object([
            "projectPath": .string(loaded.packageURL.path),
            "kind": .string(doc.source.kind.rawValue),
            "version": .integer(Int64(doc.version)),
            "source": .object([
                "width": .integer(Int64(doc.source.width)),
                "height": .integer(Int64(doc.source.height)),
                "durationSeconds": .number(doc.source.duration),
                "frameRate": .number(doc.source.frameRate),
                "hasCamera": .bool(doc.source.files.camera != nil),
                "hasMic": .bool(!doc.source.files.mic.isEmpty),
                "hasSystem": .bool(doc.source.files.system != nil),
                "hasJournal": .bool(doc.source.files.journal != nil),
            ]),
            "timelineDurationSeconds": .number(StudioTimeMap.duration(segments: segments)),
            "segments": .array(segJSON),
            "zoom": .object([
                "isIdentity": .bool(doc.zoom.isIdentity),
                "keys": .array(zoomKeys),
            ]),
            "callouts": .array(calloutsJSON),
            "cursor": .object(cursorObj),
            "clicks": .object([
                "enabled": .bool(doc.clicks.enabled),
                "style": .object([
                    "color": .object([
                        "r": .number(doc.clicks.style.red),
                        "g": .number(doc.clicks.style.green),
                        "b": .number(doc.clicks.style.blue),
                    ]),
                    "diameter": .number(doc.clicks.style.diameter),
                    "filled": .bool(doc.clicks.style.filled),
                    "animate": .bool(doc.clicks.style.animate),
                ]),
            ]),
            "keys": .object([
                "visible": .bool(doc.keys.visible),
                "shortcutsOnly": .bool(doc.keys.shortcutsOnly),
            ]),
            "camera": cameraJSON,
            "background": StyleJSONParser.backgroundStyleToJSON(doc.background.style),
            "blur": .object([
                "intensity": .number(doc.blur.intensity),
                "shutterAngle": .number(doc.blur.shutterAngle),
                "maxSamples": .integer(Int64(doc.blur.maxSamples)),
            ]),
            "audio": .object([
                "micMuted": .bool(doc.audio.micMuted),
                "micGain": .number(doc.audio.micGain),
                "systemMuted": .bool(doc.audio.systemMuted),
                "systemGain": .number(doc.audio.systemGain),
                "mixedMuted": .bool(doc.audio.mixedMuted),
                "mixedGain": .number(doc.audio.mixedGain),
                "mono": .bool(doc.audio.mono),
                "speedMode": .string(doc.audio.speedMode.rawValue),
            ]),
            "availablePresets": .array(StudioExportPreset.builtins.map { .string($0.id) }),
        ])
    }
}
