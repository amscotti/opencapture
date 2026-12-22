import CoreGraphics
import Foundation
import OCCapture
import OCCore
import Testing

@testable import opencapture_mcp

private struct StubPermissionChecker: PermissionChecking {
    let granted: Bool
    func hasScreenRecordingPermission() -> Bool { granted }
}

private struct StubSCKGateway: SCKGateway {
    let display: ShareableDisplay
    let image: CGImage

    func shareableContent() async throws -> ShareableContentSnapshot {
        ShareableContentSnapshot(displays: [display], windows: [])
    }

    func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage {
        _ = display
        _ = excludingWindowIDs
        return image
    }

    func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage {
        _ = window
        _ = pixelSize
        return image
    }
}

private final class RecordingURLOpener: URLOpening, @unchecked Sendable {
    var opened: [URL] = []
    func open(_ url: URL) throws {
        opened.append(url)
    }
}

@Suite struct CaptureAndHandoffTests {
    private static func makeImage(width: Int = 200, height: Int = 100) throws -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    @Test func missingPermissionFailsFastWithOCCAP002() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-cap-denied")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let display = ShareableDisplay(
            displayID: 1, frameQuartzPoints: CGRect(x: 0, y: 0, width: 200, height: 100),
            pixelWidth: 200, pixelHeight: 100)
        let tool = CaptureDisplayTool(
            policy: policy,
            permissions: StubPermissionChecker(granted: false),
            gateway: StubSCKGateway(display: display, image: try Self.makeImage()))
        let result = try await tool.call(arguments: [
            "outputPath": .string(workspace.fileURL(named: "out.png").path)
        ])
        #expect(result.isError)
        #expect(result.text.contains("OC-CAP-002"))
    }

    @Test func captureDisplayAndRegionWriteEncodedImageViaMockGateway() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-cap-ok")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let display = ShareableDisplay(
            displayID: 1, frameQuartzPoints: CGRect(x: 0, y: 0, width: 200, height: 100),
            pixelWidth: 200, pixelHeight: 100)
        let gateway = StubSCKGateway(display: display, image: try Self.makeImage())

        let fullURL = workspace.fileURL(named: "full.png")
        let fullRes = try await CaptureDisplayTool(
            policy: policy, permissions: StubPermissionChecker(granted: true), gateway: gateway
        ).call(arguments: ["outputPath": .string(fullURL.path)])
        #expect(!fullRes.isError)
        #expect(FileManager.default.fileExists(atPath: fullURL.path))

        let regionURL = workspace.fileURL(named: "region.png")
        let regionRes = try await CaptureRegionTool(
            policy: policy, permissions: StubPermissionChecker(granted: true), gateway: gateway
        ).call(arguments: [
            "x": .number(10), "y": .number(10), "width": .number(80), "height": .number(40),
            "outputPath": .string(regionURL.path),
        ])
        #expect(!regionRes.isError)
        #expect(FileManager.default.fileExists(atPath: regionURL.path))
    }

    @Test func openInAppValidatesCommandsAndPaths() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-open-test")
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))
        let opener = RecordingURLOpener()
        let tool = OpenInAppTool(policy: policy, opener: opener)

        let imageURL = workspace.fileURL(named: "shot.png")
        try Data([0x89, 0x50]).write(to: imageURL)

        let okAnnotate = try await tool.call(arguments: [
            "command": .string("annotate"),
            "file": .string(imageURL.path),
        ])
        #expect(!okAnnotate.isError)
        #expect(opener.opened.last?.scheme == "opencapture")
        #expect(opener.opened.last?.host == "annotate")

        let okRecord = try await tool.call(arguments: [
            "command": .string("record"),
            "mode": .string("display"),
            "gif": .bool(true),
        ])
        #expect(!okRecord.isError)
        #expect(opener.opened.last?.host == "record")

        await #expect(throws: MCPProtocolError.self) {
            _ = try await tool.call(arguments: ["command": .string("capture")])
        }
        await #expect(throws: MCPProtocolError.self) {
            _ = try await tool.call(arguments: ["command": .string("settings"), "pane": .string("nonexistent")])
        }
    }
}
