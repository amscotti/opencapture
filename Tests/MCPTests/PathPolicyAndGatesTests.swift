import Foundation
import Testing

@testable import opencapture_mcp

@Suite struct PathPolicyAndGatesTests {
    private func makeWorkspace() throws -> TempWorkspace {
        try TempWorkspace(prefix: "mcp-policy-test")
    }

    @Test func configRejectsRelativeAndUnknownFlags() {
        #expect(throws: MCPConfig.ParseError.self) {
            _ = try MCPConfig.parse(arguments: ["--allowed-dir", "relative/path"])
        }
        #expect(throws: MCPConfig.ParseError.self) {
            _ = try MCPConfig.parse(arguments: ["--allow-read-dir", "./here"])
        }
        #expect(throws: MCPConfig.ParseError.self) {
            _ = try MCPConfig.parse(arguments: ["--bogus"])
        }
    }

    @Test func defaultRegistryExcludesPrivilegedTools() throws {
        let workspace = try makeWorkspace()
        defer { workspace.cleanup() }
        let config = MCPConfig(allowedWriteDirs: [workspace.directory])
        let policy = PathPolicy(config: config)
        let names = Set(MCPToolRegistry.defaultTools(config: config, policy: policy).map(\.definition.name))

        #expect(names.contains("ocr_image"))
        #expect(names.contains("annotate_image"))
        #expect(names.contains("export_image"))
        #expect(names.contains("stitch_scroll_frames"))
        #expect(names.contains("studio_create_project"))
        #expect(names.contains("studio_render_frame"))
        #expect(names.contains("studio_export_video"))
        #expect(!names.contains("history_list"))
        #expect(!names.contains("history_report"))
        #expect(!names.contains("capture_display"))
        #expect(!names.contains("capture_region"))
        #expect(!names.contains("open_in_app"))
    }

    @Test func rejectsRemoteHostBearingRelativeAndBadExtensions() throws {
        let workspace = try makeWorkspace()
        defer { workspace.cleanup() }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [workspace.directory]))

        for bad in [
            "https://example.com/a.png",
            "http://127.0.0.1/a.png",
            "file://localhost/tmp/a.png",
            "file://fileserver/share/a.png",
            "relative/a.png",
            workspace.directory.appendingPathComponent("script.sh").path,
            workspace.directory.appendingPathComponent("noext").path,
        ] {
            #expect(throws: MCPProtocolError.self) {
                _ = try policy.validateWriteURL(
                    bad, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: true)
            }
        }
    }

    @Test func rejectsTraversalSymlinkEscapeAndOverwrite() throws {
        let allowed = try makeWorkspace()
        let outside = try makeWorkspace()
        defer {
            allowed.cleanup()
            outside.cleanup()
        }
        let policy = PathPolicy(config: MCPConfig(allowedWriteDirs: [allowed.directory]))

        let traversal = allowed.directory.appendingPathComponent("../\(outside.directory.lastPathComponent)/x.png").path
        #expect(throws: MCPProtocolError.self) {
            _ = try policy.validateWriteURL(
                traversal, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: true)
        }

        let escapeLink = allowed.directory.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outside.directory)
        let throughSymlink = escapeLink.appendingPathComponent("future.png").path
        #expect(throws: MCPProtocolError.self) {
            _ = try policy.validateWriteURL(
                throughSymlink, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: true)
        }

        let existing = allowed.fileURL(named: "existing.png")
        try Data([1, 2, 3]).write(to: existing)
        #expect(throws: MCPProtocolError.self) {
            _ = try policy.validateWriteURL(
                existing.path, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: false)
        }
        let allowedWrite = try policy.validateWriteURL(
            existing.path, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: true)
        #expect(allowedWrite.path == existing.standardizedFileURL.resolvingSymlinksInPath().path)
    }

    @Test func enforcesReadOnlyVsWriteRoots() throws {
        let readRoot = try makeWorkspace()
        let writeRoot = try makeWorkspace()
        defer {
            readRoot.cleanup()
            writeRoot.cleanup()
        }
        let input = readRoot.fileURL(named: "in.png")
        try Data([0x89, 0x50]).write(to: input)
        let policy = PathPolicy(
            config: MCPConfig(allowedWriteDirs: [writeRoot.directory], allowedReadDirs: [readRoot.directory]))

        _ = try policy.validateReadURL(
            input.path, parameter: "inputPath", allowedExtensions: PathPolicy.imageExtensions)
        #expect(throws: MCPProtocolError.self) {
            _ = try policy.validateWriteURL(
                input.path, parameter: "outputPath", allowedExtensions: PathPolicy.imageExtensions, overwrite: true)
        }
    }
}
