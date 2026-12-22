import CoreGraphics
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import ImageIO
import OCCore
import OCExport
import TestSupport
import Testing
import UniformTypeIdentifiers

@testable import opencapture_mcp

@Suite struct HeadlessToolsSmokeTests {
    private static func makeTextPNG(text: String, width: Int = 360, height: Int = 120) throws -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 40, nil)
        let attr = NSAttributedString(
            string: text,
            attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ])
        let line = CTLineCreateWithAttributedString(attr)
        context.textPosition = CGPoint(x: 24, y: 42)
        CTLineDraw(line, context)

        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return Data(data)
    }

    private static func makeStripedPNG(yOffset: Int, width: Int = 240, height: Int = 200, url: URL) throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for localY in 0..<height {
            let worldY = localY + yOffset
            let stripe = ((worldY / 16) + (worldY / 48) * 3) % 7
            let palette: [(CGFloat, CGFloat, CGFloat)] = [
                (0.15, 0.25, 0.85), (0.85, 0.2, 0.2), (0.15, 0.7, 0.35), (0.95, 0.65, 0.1),
                (0.2, 0.2, 0.25), (0.65, 0.2, 0.75), (0.1, 0.75, 0.8),
            ]
            let color = palette[stripe]
            let fine = CGFloat((worldY * 37) % 100) / 300.0
            let bandWidth = 40 + ((worldY / 12) * 29) % 180
            context.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1))
            context.fill(CGRect(x: 0, y: height - 1 - localY, width: width, height: 1))
            context.setFillColor(CGColor(red: color.0, green: color.1, blue: min(1, color.2 + fine), alpha: 1))
            context.fill(CGRect(x: (worldY * 7) % 40, y: height - 1 - localY, width: bandWidth, height: 1))
        }
        let image = try #require(context.makeImage())
        let dest = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    private static func makeShortMP4(url: URL, width: Int = 160, height: Int = 120, frames: Int = 15) async throws {
        let writer = MP4FileWriter()
        try writer.start(url: url, width: width, height: height, frameRate: .fps30, codec: .h264)
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        #expect(status == kCVReturnSuccess)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            memset(base, 0x77, CVPixelBufferGetBytesPerRow(pixels) * height)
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

    @Test func ocrAnnotateAndExportRoundTripIncludingWebPRefusal() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-headless-test")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))

        let inputURL = workspace.fileURL(named: "sample.png")
        try Self.makeTextPNG(text: "HELLO MCP").write(to: inputURL)

        let ocrResult = try await OCRTool(policy: policy).call(arguments: [
            "inputPath": .string(inputURL.path),
            "level": .string("accurate"),
        ])
        #expect(!ocrResult.isError)
        #expect(ocrResult.text.uppercased().contains("HELLO"))
        #expect(ocrResult.text.contains("normalizedTopLeft"))
        #expect(ocrResult.text.contains("pixelBox"))

        let projectURL = workspace.fileURL(named: "edited.ocproj")
        let annotatedPNG = workspace.fileURL(named: "annotated.png")
        let annotateResult = try await AnnotateImageTool(policy: policy).call(arguments: [
            "inputPath": .string(inputURL.path),
            "outputImagePath": .string(annotatedPNG.path),
            "outputProjectPath": .string(projectURL.path),
            "operations": .array([
                .object([
                    "type": .string("rectangle"),
                    "x": .number(10), "y": .number(10), "width": .number(120), "height": .number(60),
                ]),
                .object([
                    "type": .string("arrow"),
                    "startX": .number(20), "startY": .number(90), "endX": .number(200), "endY": .number(90),
                ]),
                .object([
                    "type": .string("obscure"),
                    "x": .number(200), "y": .number(20), "width": .number(80), "height": .number(40),
                    "effect": .string("opaqueFill"),
                ]),
                .object([
                    "type": .string("background"),
                    "padding": .number(24),
                    "color": .object(["r": .number(0.2), "g": .number(0.3), "b": .number(0.8)]),
                ]),
            ]),
        ])
        #expect(!annotateResult.isError)
        #expect(FileManager.default.fileExists(atPath: annotatedPNG.path))
        #expect(FileManager.default.fileExists(atPath: projectURL.path))

        let jpegURL = workspace.fileURL(named: "exported.jpg")
        let exportJPEG = try await ExportImageTool(policy: policy).call(arguments: [
            "inputPath": .string(projectURL.path),
            "outputPath": .string(jpegURL.path),
            "format": .string("jpeg"),
            "quality": .number(0.85),
        ])
        #expect(!exportJPEG.isError)
        #expect(FileManager.default.fileExists(atPath: jpegURL.path))

        let webpURL = workspace.fileURL(named: "refused.webp")
        do {
            _ = try await ExportImageTool(policy: policy).call(arguments: [
                "inputPath": .string(projectURL.path),
                "outputPath": .string(webpURL.path),
                "format": .string("webp"),
            ])
            Issue.record("Expected webp refusal with OC-EXP-002")
        } catch let error as OCError {
            #expect(error.code == .encoderUnavailable)
            #expect(error.code.rawValue == "OC-EXP-002")
        }
    }

    @Test func stitchScrollFramesRoundTrip() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-scroll-test")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))

        let frame1 = workspace.fileURL(named: "f1.png")
        let frame2 = workspace.fileURL(named: "f2.png")
        let stitched = workspace.fileURL(named: "stitched.png")
        try Self.makeStripedPNG(yOffset: 0, url: frame1)
        try Self.makeStripedPNG(yOffset: 60, url: frame2)

        let result = try await StitchScrollFramesTool(policy: policy).call(arguments: [
            "framePaths": .array([.string(frame1.path), .string(frame2.path)]),
            "axis": .string("vertical"),
            "outputPath": .string(stitched.path),
        ])
        #expect(!result.isError)
        #expect(FileManager.default.fileExists(atPath: stitched.path))
    }

    @Test func studioCreateRenderAndExportRoundTrip() async throws {
        try await EncoderGate.run {
            let workspace = try TempWorkspace(prefix: "mcp-studio-test")
            defer { workspace.cleanup() }
            let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))

            let movieURL = workspace.fileURL(named: "input.mp4")
            let projectURL = workspace.fileURL(named: "studio.ocproj")
            let frameURL = workspace.fileURL(named: "frame.png")
            let exportedURL = workspace.fileURL(named: "output.mp4")
            try await Self.makeShortMP4(url: movieURL)

            let createResult = try await StudioCreateProjectTool(policy: policy).call(arguments: [
                "sourcePath": .string(movieURL.path),
                "outputProjectPath": .string(projectURL.path),
            ])
            #expect(!createResult.isError)
            #expect(FileManager.default.fileExists(atPath: projectURL.path))

            let renderResult = try await StudioRenderFrameTool(policy: policy).call(arguments: [
                "projectPath": .string(projectURL.path),
                "timelineSeconds": .number(0.1),
                "outputPath": .string(frameURL.path),
            ])
            #expect(!renderResult.isError)
            #expect(FileManager.default.fileExists(atPath: frameURL.path))

            let exportResult = try await StudioExportVideoTool(policy: policy, logger: MCPLogger(handle: nil)).call(
                arguments: [
                    "projectPath": .string(projectURL.path),
                    "outputPath": .string(exportedURL.path),
                    "presetId": .string("source-size"),
                ])
            #expect(!exportResult.isError)
            #expect(FileManager.default.fileExists(atPath: exportedURL.path))
        }
    }
}
