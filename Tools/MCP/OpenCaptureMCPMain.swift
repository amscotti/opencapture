import Foundation

@main
struct OpenCaptureMCPMain {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--help") || arguments.contains("-h") {
            fputs(MCPConfig.usage + "\n", stderr)
            exit(0)
        }
        let config: MCPConfig
        do {
            config = try MCPConfig.parse(arguments: arguments)
        } catch {
            fputs("opencapture-mcp error: \(error)\n\(MCPConfig.usage)\n", stderr)
            exit(2)
        }
        let logger = MCPLogger()
        let policy = PathPolicy(config: config)
        let tools = MCPToolRegistry.defaultTools(config: config, policy: policy, logger: logger)
        logger.note(
            "status=starting tools=\(tools.count) writeRoots=\(config.allowedWriteDirs.count) "
                + "readRoots=\(config.effectiveReadDirs.count) history=\(config.allowHistory) "
                + "capture=\(config.allowCapture) openApp=\(config.allowOpenApp)")
        let server = MCPServer(tools: tools, logger: logger)
        await server.run()
        logger.note("status=stopped")
    }
}
