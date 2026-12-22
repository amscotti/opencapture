import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import OCBackground
import OCCore
import OCExport
import TestSupport
import Testing
import UniformTypeIdentifiers

@testable import opencapture_mcp

@Suite struct Phase2ToolsTests {
    private static func makeBlankPNG(url: URL, width: Int = 320, height: Int = 240) throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let dest = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    private static func makeShortMP4(url: URL, width: Int = 160, height: Int = 120, frames: Int = 30) async throws {
        let writer = MP4FileWriter()
        try writer.start(url: url, width: width, height: height, frameRate: .fps30, codec: .h264)
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        #expect(status == kCVReturnSuccess)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            memset(base, 0x55, CVPixelBufferGetBytesPerRow(pixels) * height)
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        for idx in 0..<frames {
            let pts = CMTime(value: CMTimeValue(idx), timescale: 30)
            var appended = false
            for _ in 0..<50 {
                if writer.append(pixels, at: pts) {
                    appended = true
                    break
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            #expect(appended)
        }
        _ = try await writer.finish()
    }

    private static func decodeJSON(_ result: MCPToolResult) throws -> [String: JSONRPCValue] {
        let data = try #require(result.text.data(using: .utf8))
        let decoded = try JSONDecoder().decode(JSONRPCValue.self, from: data)
        return try #require(decoded.objectValue)
    }

    private static func expectInvalidParams(_ block: () async throws -> Void) async {
        do {
            try await block()
            Issue.record("Expected MCPProtocolError.invalidParams")
        } catch let error as MCPProtocolError {
            #expect(error.code == JSONRPCErrorObject.invalidParams)
        } catch {
            Issue.record("Expected MCPProtocolError.invalidParams, got \(error)")
        }
    }

    @Test func allAnnotationOpsAndProjectInspectAndRemoveRoundTrip() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-phase2-ann")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let inputURL = workspace.fileURL(named: "canvas.png")
        let projectURL = workspace.fileURL(named: "rich.ocproj")
        let renderedURL = workspace.fileURL(named: "rich.png")
        try Self.makeBlankPNG(url: inputURL)

        let designID = try #require(BackgroundLibrary.allDesigns.first?.id)
        let annotateResult = try await AnnotateImageTool(policy: policy).call(arguments: [
            "inputPath": .string(inputURL.path),
            "outputProjectPath": .string(projectURL.path),
            "outputImagePath": .string(renderedURL.path),
            "operations": .array([
                .object([
                    "type": .string("rectangle"),
                    "x": .number(10), "y": .number(10), "width": .number(80), "height": .number(50),
                ]),
                .object([
                    "type": .string("filledRectangle"),
                    "x": .number(100), "y": .number(10), "width": .number(60), "height": .number(40),
                    "color": .object(["r": .number(0.1), "g": .number(0.6), "b": .number(0.3), "a": .number(0.8)]),
                ]),
                .object([
                    "type": .string("ellipse"),
                    "x": .number(180), "y": .number(10), "width": .number(70), "height": .number(50),
                    "lineWidth": .number(3),
                ]),
                .object([
                    "type": .string("arrow"),
                    "startX": .number(20), "startY": .number(90),
                    "endX": .number(150), "endY": .number(90),
                    "controlX": .number(85), "controlY": .number(60),
                    "style": .string("curved"), "head": .string("both"),
                ]),
                .object([
                    "type": .string("line"),
                    "startX": .number(20), "startY": .number(120),
                    "endX": .number(200), "endY": .number(120),
                ]),
                .object([
                    "type": .string("pencil"),
                    "points": .array([
                        .object(["x": .number(10), "y": .number(140)]),
                        .object(["x": .number(40), "y": .number(160)]),
                        .object(["x": .number(80), "y": .number(135)]),
                    ]),
                    "lineWidth": .number(2.5),
                ]),
                .object([
                    "type": .string("highlighter"),
                    "x": .number(90), "y": .number(135), "width": .number(110), "height": .number(24),
                    "snapped": .bool(true),
                ]),
                .object([
                    "type": .string("text"),
                    "text": .string("Step 1"),
                    "x": .number(20), "y": .number(170), "width": .number(140), "height": .number(36),
                    "style": .string("heading"), "fontSize": .number(22),
                ]),
                .object([
                    "type": .string("counter"),
                    "x": .number(260), "y": .number(80),
                    "style": .string("roundedSquare"), "diameter": .number(36),
                ]),
                .object([
                    "type": .string("counter"),
                    "x": .number(260), "y": .number(130),
                ]),
                .object([
                    "type": .string("spotlight"),
                    "x": .number(10), "y": .number(10), "width": .number(100), "height": .number(70),
                    "cornerRadius": .number(10), "dimAlpha": .number(0.45),
                ]),
                .object([
                    "type": .string("obscure"),
                    "x": .number(180), "y": .number(160), "width": .number(80), "height": .number(40),
                    "effect": .string("blur"), "intensity": .number(8),
                ]),
                .object([
                    "type": .string("crop"),
                    "x": .number(4), "y": .number(4), "width": .number(300), "height": .number(220),
                    "expandFill": .object(["r": .number(1), "g": .number(1), "b": .number(1)]),
                ]),
                .object([
                    "type": .string("background"),
                    "designID": .string(designID),
                    "padding": .number(32),
                    "alignment": .string("topLeft"),
                    "aspect": .string("16:9"),
                    "cornerRadius": .number(14),
                    "shadowRadius": .number(20),
                    "shadowOpacity": .number(0.35),
                    "shadowOffsetY": .number(8),
                ]),
            ]),
        ])
        let annotateJSON = try Self.decodeJSON(annotateResult)
        let rawCreated = try #require(annotateJSON["createdObjectIds"]?.arrayValue)
        let createdIDs = rawCreated.compactMap(\.stringValue)
        #expect(createdIDs.count == 12)
        #expect(annotateJSON["objectCount"]?.intValue == 12)
        #expect(FileManager.default.fileExists(atPath: renderedURL.path))

        let inspected = try Self.decodeJSON(
            try await ProjectInspectTool(policy: policy).call(arguments: ["projectPath": .string(projectURL.path)]))
        #expect(inspected["objectCount"]?.intValue == 12)
        #expect(inspected["nextCounterNumber"]?.intValue == 3)
        #expect(inspected["background"]?.objectValue?["fill"]?.objectValue?["designID"]?.stringValue == designID)
        #expect(inspected["background"]?.objectValue?["alignment"]?.stringValue == "topLeft")
        #expect(inspected["canvas"]?.objectValue?["width"]?.doubleValue == 300)

        let updatedURL = workspace.fileURL(named: "updated.ocproj")
        let cleared = try Self.decodeJSON(
            try await AnnotateImageTool(policy: policy).call(arguments: [
                "inputPath": .string(projectURL.path),
                "outputProjectPath": .string(updatedURL.path),
                "operations": .array([
                    .object(["type": .string("remove"), "id": .string(createdIDs[0])]),
                    .object(["type": .string("crop"), "reset": .bool(true)]),
                    .object(["type": .string("background"), "enabled": .bool(false)]),
                ]),
            ]))
        #expect(cleared["objectCount"]?.intValue == 11)

        let reInspected = try Self.decodeJSON(
            try await ProjectInspectTool(policy: policy).call(arguments: ["projectPath": .string(updatedURL.path)]))
        #expect(reInspected["objectCount"]?.intValue == 11)
        #expect(reInspected["background"] == .null)
        #expect(reInspected["canvas"]?.objectValue?["width"]?.doubleValue == 320)
    }

    @Test func annotationOpValidationRejectsInvalidInputs() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-phase2-ann-invalid")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let inputURL = workspace.fileURL(named: "base.png")
        let outURL = workspace.fileURL(named: "out.png")
        try Self.makeBlankPNG(url: inputURL)

        let badOps: [JSONRPCValue] = [
            .object(["type": .string("nonexistent")]),
            .object([
                "type": .string("rectangle"),
                "x": .number(0), "y": .number(0), "width": .number(-10), "height": .number(10),
            ]),
            .object([
                "type": .string("rectangle"),
                "x": .number(0), "y": .number(0), "width": .number(20), "height": .number(20),
                "color": .object(["r": .number(2.0), "g": .number(0), "b": .number(0)]),
            ]),
            .object([
                "type": .string("arrow"),
                "startX": .number(0), "startY": .number(0), "endX": .number(10), "endY": .number(10),
                "style": .string("zigzag"),
            ]),
            .object([
                "type": .string("pencil"),
                "points": .array([.object(["x": .number(1), "y": .number(2)])]),
            ]),
            .object([
                "type": .string("text"),
                "text": .string("hi"),
                "x": .number(0), "y": .number(0), "width": .number(40), "height": .number(20),
                "style": .string("comicSans"),
            ]),
            .object([
                "type": .string("counter"),
                "x": .number(10), "y": .number(10), "number": .integer(0),
            ]),
            .object([
                "type": .string("obscure"),
                "x": .number(0), "y": .number(0), "width": .number(20), "height": .number(20),
                "effect": .string("swirl"),
            ]),
            .object([
                "type": .string("background"),
                "designID": .string("does-not-exist"),
            ]),
            .object([
                "type": .string("background"),
                "aspect": .string("21:9"),
            ]),
            .object([
                "type": .string("remove"),
                "id": .string("not-a-uuid"),
            ]),
        ]

        let tool = AnnotateImageTool(policy: policy)
        for badOp in badOps {
            await Self.expectInvalidParams {
                _ = try await tool.call(arguments: [
                    "inputPath": .string(inputURL.path),
                    "outputImagePath": .string(outURL.path),
                    "operations": .array([badOp]),
                ])
            }
        }
    }

    @Test func studioPresetsInspectUpdateAndRenderExportRoundTrip() async throws {
        try await EncoderGate.run {
            try await Self.runStudioPresetsInspectUpdateAndRenderExportRoundTrip()
        }
    }

    private static func runStudioPresetsInspectUpdateAndRenderExportRoundTrip() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-phase2-studio")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))

        let presetsJSON = try Self.decodeJSON(try await StudioListPresetsTool().call(arguments: [:]))
        let exportPresets = try #require(presetsJSON["exportPresets"]?.arrayValue)
        let bgDesigns = try #require(presetsJSON["backgroundDesigns"]?.arrayValue)
        #expect(exportPresets.count >= 4)
        #expect(!bgDesigns.isEmpty)
        let firstDesignID = try #require(bgDesigns.first?.objectValue?["id"]?.stringValue)

        let movieURL = workspace.fileURL(named: "src.mp4")
        let projectURL = workspace.fileURL(named: "orig.ocproj")
        let editedURL = workspace.fileURL(named: "edited.ocproj")
        let frameURL = workspace.fileURL(named: "edited-frame.png")
        let mp4URL = workspace.fileURL(named: "edited.mp4")
        try await Self.makeShortMP4(url: movieURL)

        _ = try await StudioCreateProjectTool(policy: policy).call(arguments: [
            "sourcePath": .string(movieURL.path),
            "outputProjectPath": .string(projectURL.path),
        ])

        let initial = try Self.decodeJSON(
            try await StudioInspectProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projectURL.path)
            ]))
        let initialDuration = try #require(initial["timelineDurationSeconds"]?.doubleValue)
        #expect(initialDuration > 0.9)
        #expect(initial["segments"]?.arrayValue?.count == 1)
        #expect(initial["availablePresets"]?.arrayValue?.isEmpty == false)

        // In-place save without overwrite: true must fail.
        await Self.expectInvalidParams {
            _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projectURL.path),
                "keys": .object(["visible": .bool(true)]),
            ])
        }

        // Copy update with multiple edits.
        let updated = try Self.decodeJSON(
            try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projectURL.path),
                "outputProjectPath": .string(editedURL.path),
                "timelineOp": .object(["op": .string("split"), "at": .number(0.5)]),
                "zoom": .object([
                    "keys": .array([
                        .object([
                            "time": .number(0.2), "centerX": .number(0.5), "centerY": .number(0.5),
                            "scale": .number(1.5), "origin": .string("manual"),
                        ])
                    ])
                ]),
                "cursor": .object([
                    "mode": .string("show"),
                    "scale": .number(1.4),
                    "smoothing": .number(0.5),
                    "highlight": .object([
                        "color": .object(["r": .number(1), "g": .number(0.8), "b": .number(0.1)]),
                        "radius": .number(24),
                        "lineWidth": .number(3),
                    ]),
                ]),
                "clicks": .object([
                    "enabled": .bool(true),
                    "style": .object(["diameter": .number(48), "filled": .bool(true), "animate": .bool(false)]),
                ]),
                "keys": .object(["visible": .bool(true), "shortcutsOnly": .bool(true)]),
                "background": .object([
                    "designID": .string(firstDesignID),
                    "padding": .number(28),
                    "aspect": .string("16:9"),
                    "cornerRadius": .number(12),
                ]),
                "blur": .object(["intensity": .number(0.4), "shutterAngle": .number(180), "maxSamples": .integer(8)]),
                "audio": .object(["micMuted": .bool(true), "systemGain": .number(0.75), "mono": .bool(true)]),
            ]))
        #expect(updated["segments"]?.arrayValue?.count == 2)
        #expect(updated["zoom"]?.objectValue?["keys"]?.arrayValue?.count == 1)
        #expect(updated["cursor"]?.objectValue?["scale"]?.doubleValue == 1.4)
        #expect(updated["clicks"]?.objectValue?["style"]?.objectValue?["diameter"]?.doubleValue == 48)
        #expect(updated["keys"]?.objectValue?["visible"]?.boolValue == true)
        #expect(updated["background"]?.objectValue?["fill"]?.objectValue?["designID"]?.stringValue == firstDesignID)
        #expect(updated["blur"]?.objectValue?["maxSamples"]?.intValue == 8)
        #expect(updated["audio"]?.objectValue?["micMuted"]?.boolValue == true)

        // Original stays unmodified.
        let origAfter = try Self.decodeJSON(
            try await StudioInspectProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projectURL.path)
            ]))
        #expect(origAfter["segments"]?.arrayValue?.count == 1)

        // In-place cut + trim + overwrite: true succeeds.
        let secondSegmentID = try #require(
            updated["segments"]?.arrayValue?.last?.objectValue?["id"]?.stringValue)
        let trimmed = try Self.decodeJSON(
            try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(editedURL.path),
                "overwrite": .bool(true),
                "timelineOp": .object([
                    "op": .string("trim"), "segmentId": .string(secondSegmentID),
                    "edge": .string("end"), "to": .number(0.85),
                ]),
            ]))
        let trimmedDuration = try #require(trimmed["timelineDurationSeconds"]?.doubleValue)
        #expect(trimmedDuration < 0.9)

        // Validation rejects camera edit on screen-only project and bad blur/zoom/cut.
        let updateTool = StudioUpdateProjectTool(policy: policy)
        await Self.expectInvalidParams {
            _ = try await updateTool.call(arguments: [
                "projectPath": .string(editedURL.path),
                "overwrite": .bool(true),
                "camera": .object(["visible": .bool(true)]),
            ])
        }
        await Self.expectInvalidParams {
            _ = try await updateTool.call(arguments: [
                "projectPath": .string(editedURL.path),
                "overwrite": .bool(true),
                "blur": .object(["shutterAngle": .number(900)]),
            ])
        }
        await Self.expectInvalidParams {
            _ = try await updateTool.call(arguments: [
                "projectPath": .string(editedURL.path),
                "overwrite": .bool(true),
                "timelineOp": .object(["op": .string("cut"), "start": .number(0), "end": .number(10)]),
            ])
        }

        // Save -> reopen -> render frame & export video.
        let renderResult = try await StudioRenderFrameTool(policy: policy).call(arguments: [
            "projectPath": .string(editedURL.path),
            "timelineSeconds": .number(0.1),
            "outputPath": .string(frameURL.path),
        ])
        #expect(!renderResult.isError)
        #expect(FileManager.default.fileExists(atPath: frameURL.path))

        let exportResult = try await StudioExportVideoTool(policy: policy, logger: MCPLogger(handle: nil)).call(
            arguments: [
                "projectPath": .string(editedURL.path),
                "outputPath": .string(mp4URL.path),
                "presetId": .string("landscape-1080p"),
            ])
        #expect(!exportResult.isError)
        let exportJSON = try Self.decodeJSON(exportResult)
        #expect(exportJSON["width"]?.intValue == 1920)
        #expect(exportJSON["height"]?.intValue == 1080)
        #expect((exportJSON["byteCount"]?.intValue ?? 0) > 1000)
        #expect(FileManager.default.fileExists(atPath: mp4URL.path))
    }

    @Test func annotateImageAndStudioSupportImageOverlayAndCustomBackground() async throws {
        let dir = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(dir) }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [dir]))

        let baseURL = dir.appendingPathComponent("base.png")
        let stickerURL = dir.appendingPathComponent("sticker.png")
        let bgURL = dir.appendingPathComponent("bg.png")
        let projURL = dir.appendingPathComponent("annotated.ocproj")
        let outURL = dir.appendingPathComponent("annotated.png")

        let baseImage = try #require(
            SyntheticCaptureImage.solid(width: 100, height: 80, red: 0.2, green: 0.2, blue: 0.2))
        let stickerImage = try #require(
            SyntheticCaptureImage.solid(width: 20, height: 20, red: 1, green: 0, blue: 0))
        let bgImage = try #require(
            SyntheticCaptureImage.solid(width: 40, height: 40, red: 0, green: 0, blue: 1))
        try GuardedImageLoader.normalizeToPNG(baseImage).write(to: baseURL)
        try GuardedImageLoader.normalizeToPNG(stickerImage).write(to: stickerURL)
        try GuardedImageLoader.normalizeToPNG(bgImage).write(to: bgURL)

        let annotateResult = try await AnnotateImageTool(policy: policy).call(arguments: [
            "inputPath": .string(baseURL.path),
            "outputProjectPath": .string(projURL.path),
            "outputImagePath": .string(outURL.path),
            "operations": .array([
                .object([
                    "type": .string("image"),
                    "imagePath": .string(stickerURL.path),
                    "x": .number(10),
                    "y": .number(10),
                    "width": .number(24),
                    "height": .number(24),
                    "cornerRadius": .number(4),
                    "opacity": .number(0.8),
                ]),
                .object([
                    "type": .string("background"),
                    "imagePath": .string(bgURL.path),
                    "padding": .number(20),
                    "shadowRadius": .number(0),
                ]),
            ]),
        ])
        #expect(!annotateResult.isError)
        let inspected = try Self.decodeJSON(
            try await ProjectInspectTool(policy: policy).call(arguments: [
                "projectPath": .string(projURL.path)
            ]))
        #expect(inspected["objectCount"]?.intValue == 1)
        #expect(inspected["background"]?.objectValue?["fill"]?.objectValue?["kind"]?.stringValue == "customImage")

        let outImage = try GuardedImageLoader.loadImage(from: outURL)
        let corner = try #require(SyntheticCaptureImage.pixel(outImage, pointX: 2, pointY: 2))
        #expect(corner.blue > 200 && corner.red < 40)

        // Studio custom background -> render frame verifies pixel color + assets/.
        let movieURL = dir.appendingPathComponent("clip.mp4")
        try await Self.makeShortMP4(url: movieURL, width: 128, height: 96, frames: 15)
        let studioProjURL = dir.appendingPathComponent("studio-bg.ocproj")
        let studioFrameURL = dir.appendingPathComponent("studio-frame.png")
        try await EncoderGate.run {
            _ = try await StudioCreateProjectTool(policy: policy).call(arguments: [
                "sourcePath": .string(movieURL.path),
                "outputProjectPath": .string(studioProjURL.path),
            ])
            let updated = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(studioProjURL.path),
                    "overwrite": .bool(true),
                    "background": .object([
                        "imagePath": .string(bgURL.path),
                        "padding": .number(20),
                        "shadowRadius": .number(0),
                    ]),
                ]))
            #expect(updated["background"]?.objectValue?["fill"]?.objectValue?["kind"]?.stringValue == "customImage")
            let renderResult = try await StudioRenderFrameTool(policy: policy).call(arguments: [
                "projectPath": .string(studioProjURL.path),
                "timelineSeconds": .number(0.1),
                "outputPath": .string(studioFrameURL.path),
            ])
            #expect(!renderResult.isError)
        }
        let studioFrame = try GuardedImageLoader.loadImage(from: studioFrameURL)
        let studioCorner = try #require(SyntheticCaptureImage.pixel(studioFrame, pointX: 2, pointY: 2))
        #expect(studioCorner.blue > 200 && studioCorner.red < 40)
    }

    @Test func studioSetRateRemapsZoomValidatesBoundsAndExportsExpectedDuration() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-studio-rate")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let movieURL = workspace.fileURL(named: "rate-src.mp4")
        let projURL = workspace.fileURL(named: "rate.ocproj")
        let frameURL = workspace.fileURL(named: "rate-frame.png")
        let mp4URL = workspace.fileURL(named: "rate-out.mp4")
        // 30 frames @ 30fps = 1.0s movie.
        try await Self.makeShortMP4(url: movieURL, width: 160, height: 120, frames: 30)

        try await EncoderGate.run {
            let created = try Self.decodeJSON(
                try await StudioCreateProjectTool(policy: policy).call(arguments: [
                    "sourcePath": .string(movieURL.path),
                    "outputProjectPath": .string(projURL.path),
                ]))
            #expect(abs((created["frameRate"]?.doubleValue ?? 0) - 30.0) < 0.1)

            // Seed a zoom key at 0.5s before speeding up 2x.
            _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projURL.path),
                "overwrite": .bool(true),
                "zoom": .object([
                    "keys": .array([
                        .object([
                            "time": .number(0.5),
                            "centerX": .number(0.5),
                            "centerY": .number(0.5),
                            "scale": .number(1.5),
                        ])
                    ])
                ]),
            ])
            let inspectedBefore = try Self.decodeJSON(
                try await StudioInspectProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path)
                ]))
            let segID = try #require(
                inspectedBefore["segments"]?.arrayValue?.first?.objectValue?["id"]?.stringValue)

            // Invalid rates must fail with JSON-RPC -32602.
            for badRate in [0.0, -1.0, 0.1, 10.0] {
                await Self.expectInvalidParams {
                    _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                        "projectPath": .string(projURL.path),
                        "overwrite": .bool(true),
                        "timelineOp": .object([
                            "op": .string("setRate"),
                            "segmentId": .string(segID),
                            "rate": .number(badRate),
                        ]),
                    ])
                }
            }
            await Self.expectInvalidParams {
                _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "audio": .object(["speedMode": .string("bogus")]),
                ])
            }

            // Apply 2x speed and verify inspect, zoom remap, render frame, and export duration.
            let updated = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "timelineOp": .object([
                        "op": .string("setRate"),
                        "segmentId": .string(segID),
                        "rate": .number(2.0),
                    ]),
                    "audio": .object(["speedMode": .string("timePitch")]),
                ]))
            let segAfter = try #require(updated["segments"]?.arrayValue?.first?.objectValue)
            #expect(segAfter["rate"]?.doubleValue == 2.0)
            #expect(updated["audio"]?.objectValue?["speedMode"]?.stringValue == "timePitch")
            let expectedDuration = try #require(updated["timelineDurationSeconds"]?.doubleValue)
            #expect(abs(expectedDuration - 0.5) < 0.05)
            let zoomTime = try #require(
                updated["zoom"]?.objectValue?["keys"]?.arrayValue?.first?.objectValue?["time"]?.doubleValue)
            #expect(abs(zoomTime - 0.25) < 0.01)

            let renderResult = try await StudioRenderFrameTool(policy: policy).call(arguments: [
                "projectPath": .string(projURL.path),
                "timelineSeconds": .number(0.25),
                "outputPath": .string(frameURL.path),
            ])
            #expect(!renderResult.isError)
            #expect(FileManager.default.fileExists(atPath: frameURL.path))

            let exportJSON = try Self.decodeJSON(
                try await StudioExportVideoTool(policy: policy, logger: MCPLogger(handle: nil)).call(
                    arguments: [
                        "projectPath": .string(projURL.path),
                        "outputPath": .string(mp4URL.path),
                        "presetId": .string("source-size"),
                    ]))
            let exportedDuration = try #require(exportJSON["durationSeconds"]?.doubleValue)
            #expect(abs(exportedDuration - expectedDuration) <= (1.0 / 30.0) + 0.02)
        }
    }

    @Test func studioCalloutOpsRoundTripAndValidation() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-studio-callouts")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let movieURL = workspace.fileURL(named: "callout-src.mp4")
        let projURL = workspace.fileURL(named: "callout.ocproj")
        let frameURL = workspace.fileURL(named: "callout-frame.png")
        try await Self.makeShortMP4(url: movieURL, width: 160, height: 120, frames: 30)

        try await EncoderGate.run {
            _ = try await StudioCreateProjectTool(policy: policy).call(arguments: [
                "sourcePath": .string(movieURL.path),
                "outputProjectPath": .string(projURL.path),
            ])
            let initial = try Self.decodeJSON(
                try await StudioInspectProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path)
                ]))
            #expect(initial["callouts"]?.arrayValue?.isEmpty == true)

            let added = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object([
                        "op": .string("add"),
                        "kind": .string("text"),
                        "startTime": .number(0.0),
                        "endTime": .number(0.9),
                        "fadeDuration": .number(0.0),
                        "text": .string("Top story"),
                        "anchorX": .number(0.5),
                        "anchorY": .number(0.25),
                    ]),
                ]))
            let firstCallout = try #require(added["callouts"]?.arrayValue?.first?.objectValue)
            let calloutID = try #require(firstCallout["id"]?.stringValue)
            #expect(firstCallout["text"]?.stringValue == "Top story")

            let updated = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object([
                        "op": .string("update"),
                        "id": .string(calloutID),
                        "text": .string("Updated note"),
                    ]),
                ]))
            #expect(
                updated["callouts"]?.arrayValue?.first?.objectValue?["text"]?.stringValue == "Updated note")

            let renderResult = try await StudioRenderFrameTool(policy: policy).call(arguments: [
                "projectPath": .string(projURL.path),
                "timelineSeconds": .number(0.5),
                "outputPath": .string(frameURL.path),
            ])
            #expect(!renderResult.isError)
            #expect(FileManager.default.fileExists(atPath: frameURL.path))

            // Invalid callout ops must fail with -32602.
            await Self.expectInvalidParams {
                _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object(["op": .string("bogus")]),
                ])
            }
            await Self.expectInvalidParams {
                _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object([
                        "op": .string("add"),
                        "kind": .string("arrow"),
                        "startTime": .number(0.5),
                        "endTime": .number(0.2),
                    ]),
                ])
            }
            await Self.expectInvalidParams {
                _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object([
                        "op": .string("remove"),
                        "id": .string(UUID().uuidString),
                    ]),
                ])
            }

            let removed = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object(["op": .string("remove"), "id": .string(calloutID)]),
                ]))
            #expect(removed["callouts"]?.arrayValue?.isEmpty == true)

            _ = try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                "projectPath": .string(projURL.path),
                "overwrite": .bool(true),
                "calloutOp": .object([
                    "op": .string("add"),
                    "kind": .string("box"),
                    "startTime": .number(0.1),
                    "endTime": .number(0.8),
                ]),
            ])
            let cleared = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "calloutOp": .object(["op": .string("clear")]),
                ]))
            #expect(cleared["callouts"]?.arrayValue?.isEmpty == true)

            // Verify highlight.enabled: false clears cursor highlight and mode: "hide" persists.
            let withHighlight = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "cursor": .object([
                        "mode": .string("show"),
                        "highlight": .object(["enabled": .bool(true), "radius": .number(20)]),
                    ]),
                ]))
            #expect(withHighlight["cursor"]?.objectValue?["highlight"] != nil)

            let highlightOff = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "cursor": .object([
                        "highlight": .object(["enabled": .bool(false)])
                    ]),
                ]))
            #expect(highlightOff["cursor"]?.objectValue?["highlight"] == nil)

            let broll = try Self.decodeJSON(
                try await StudioUpdateProjectTool(policy: policy).call(arguments: [
                    "projectPath": .string(projURL.path),
                    "overwrite": .bool(true),
                    "cursor": .object(["mode": .string("hide")]),
                ]))
            #expect(broll["cursor"]?.objectValue?["mode"]?.stringValue == "hide")
        }
    }
}
