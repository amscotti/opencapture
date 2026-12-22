import Foundation
import Testing

@testable import opencapture_mcp

@Suite struct JSONRPCFramingTests {
    @Test func initializePingToolsListAndNotification() async throws {
        let server = MCPServer(tools: [], logger: MCPLogger(handle: nil))

        let initLine = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#.utf8)
        let initResp = try #require(await server.handleLine(initLine))
        #expect(initResp.id == .integer(1))
        #expect(initResp.error == nil)
        #expect(initResp.result?.objectValue?["protocolVersion"]?.stringValue == MCPServer.protocolVersion)

        let notifyLine = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)
        #expect(await server.handleLine(notifyLine) == nil)

        let pingLine = Data(#"{"jsonrpc":"2.0","id":"abc","method":"ping"}"#.utf8)
        let pingResp = try #require(await server.handleLine(pingLine))
        #expect(pingResp.id == .string("abc"))
        #expect(pingResp.error == nil)

        let listLine = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8)
        let listResp = try #require(await server.handleLine(listLine))
        #expect(listResp.result?.objectValue?["tools"]?.arrayValue?.isEmpty == true)
    }

    @Test func returnsStandardErrorCodes() async throws {
        let server = MCPServer(tools: [], logger: MCPLogger(handle: nil))

        let badJSON = try #require(await server.handleLine(Data("{not-json".utf8)))
        #expect(badJSON.error?.code == JSONRPCErrorObject.parseError)

        let badVersion = try #require(
            await server.handleLine(Data(#"{"jsonrpc":"1.0","id":1,"method":"ping"}"#.utf8)))
        #expect(badVersion.error?.code == JSONRPCErrorObject.invalidRequest)

        let unknownMethod = try #require(
            await server.handleLine(Data(#"{"jsonrpc":"2.0","id":2,"method":"does/not/exist"}"#.utf8)))
        #expect(unknownMethod.error?.code == JSONRPCErrorObject.methodNotFound)

        let unknownTool = try #require(
            await server.handleLine(
                Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"nope"}}"#.utf8)))
        #expect(unknownTool.error?.code == JSONRPCErrorObject.methodNotFound)

        let badParams = try #require(
            await server.handleLine(Data(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{}}"#.utf8)))
        #expect(badParams.error?.code == JSONRPCErrorObject.invalidParams)
    }

    @Test func pipeLoopEmitsOnlyPureJSONLines() async throws {
        let inPipe = Pipe()
        let outPipe = Pipe()
        let server = MCPServer(tools: [], logger: MCPLogger(handle: nil))

        let payload =
            [
                #"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#,
                #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
                #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#,
            ].joined(separator: "\n") + "\n"
        try inPipe.fileHandleForWriting.write(contentsOf: Data(payload.utf8))
        try inPipe.fileHandleForWriting.close()

        await server.run(input: inPipe.fileHandleForReading, output: outPipe.fileHandleForWriting)
        try outPipe.fileHandleForWriting.close()

        let rawOutput = try outPipe.fileHandleForReading.readToEnd() ?? Data()
        let text = try #require(String(data: rawOutput, encoding: .utf8))
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        for line in lines {
            let decoded = try JSONDecoder().decode(JSONRPCResponse.self, from: Data(line.utf8))
            #expect(decoded.jsonrpc == "2.0")
            #expect(decoded.error == nil)
        }
    }

    @Test func interactivePipeRespondsBeforeEOF() async throws {
        let server = MCPServer(tools: [], logger: MCPLogger(handle: nil))
        let inPipe = Pipe()
        let outPipe = Pipe()
        let loopTask = Task {
            await server.run(input: inPipe.fileHandleForReading, output: outPipe.fileHandleForWriting)
        }

        // Write one small request WITHOUT closing stdin.
        let request = #"{"jsonrpc":"2.0","id":99,"method":"ping"}"# + "\n"
        try inPipe.fileHandleForWriting.write(contentsOf: Data(request.utf8))
        let lineData = outPipe.fileHandleForReading.availableData
        let decoded = try JSONDecoder().decode(JSONRPCResponse.self, from: lineData)
        #expect(decoded.id == .integer(99))
        #expect(decoded.error == nil)

        try inPipe.fileHandleForWriting.close()
        await loopTask.value
        try outPipe.fileHandleForWriting.close()
    }
}
