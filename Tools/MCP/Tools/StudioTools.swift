import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCCore
import OCExport
import OCRecording
import OCSettings
import OCStudio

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

public struct StudioRenderFrameTool: MCPToolHandler {
    private let policy: PathPolicy

    public init(policy: PathPolicy) {
        self.policy = policy
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "studio_render_frame",
            description:
                "Renders one timeline frame from a Studio .ocproj through StudioRenderGraph and writes it to a local image file.",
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
        let inputs = StudioFrameInputs(
            document: loaded.document,
            timelineTime: timelineSeconds,
            journal: journal,
            screenFrame: { _ in capturedScreen },
            cameraFrame: { _ in capturedCamera },
            proxyScale: 1)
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
        let duration = StudioTimeMap.duration(segments: StudioTimeMap.normalized(revision.document.segments))
        let canvas = StudioExportSizing.canvasSize(
            preset: preset, sourceWidth: revision.document.source.width, sourceHeight: revision.document.source.height)
        return .json(
            .object([
                "outputPath": .string(outputURL.path),
                "presetId": .string(preset.id),
                "durationSeconds": .number(duration),
                "width": .integer(Int64(canvas.0)),
                "height": .integer(Int64(canvas.1)),
            ]))
    }
}
