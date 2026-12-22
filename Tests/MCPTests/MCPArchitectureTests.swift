import Foundation
import Testing

@Suite struct MCPArchitectureTests {
    private static let forbiddenNetworkTokens = [
        "URLSession",
        "NSURLConnection",
        "URLRequest",
        "import Network",
        "NWConnection",
        "NWListener",
        "NWParameters",
        "NWEndpoint",
        "NWBrowser",
        "NWPathMonitor",
        "CFSocket",
        "CFStreamCreatePairWithSocket",
        "getaddrinfo",
        "WKWebView",
        "NEFilterProvider",
    ]

    private static let forbiddenMCPTokens = [
        "import SwiftUI",
        "import AppKit",
        "CGEvent",
        "LiveScrollWheelPoster",
    ]

    private static var mcpRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Tools/MCP", isDirectory: true)
    }

    @Test func mcpSourcesHaveZeroNetworkAndForbiddenTokens() throws {
        let enumerator = try #require(FileManager.default.enumerator(at: Self.mcpRoot, includingPropertiesForKeys: nil))
        let swiftFiles = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(!swiftFiles.isEmpty)
        for file in swiftFiles {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in Self.forbiddenNetworkTokens + Self.forbiddenMCPTokens {
                #expect(!source.contains(token), "\(file.lastPathComponent) contains forbidden token \(token)")
            }
        }
    }
}
