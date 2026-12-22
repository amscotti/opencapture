import Foundation
import OCCore
import OCHistory
import Testing

@testable import opencapture_mcp

@Suite struct HistoryReaderTests {
    @Test func readsValidIndexWithoutMutatingDirectory() async throws {
        let workspace = try TempWorkspace(prefix: "mcp-history-test")
        defer { workspace.cleanup() }
        let id = UUID()
        let itemDir = workspace.directory.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
        let original = itemDir.appendingPathComponent("original.png")
        try Data(repeating: 0xAA, count: 128).write(to: original)

        let entry = HistoryEntry(
            id: id,
            capturedAt: Date(timeIntervalSince1970: 1_760_000_000),
            kind: .screenshot,
            captureKind: .area,
            displayName: "Shot 1",
            filename: "shot1.png",
            sourceApp: "Safari",
            byteCount: 128,
            pixelWidth: 100,
            pixelHeight: 80,
            originalRelativePath: "original.png")
        let index = HistoryIndex(version: HistoryLayout.indexVersion, entries: [entry])
        let indexURL = workspace.directory.appendingPathComponent(HistoryLayout.indexFilename)
        try JSONEncoder().encode(index).write(to: indexURL)

        let listResult = try await HistoryListTool(historyRoot: workspace.directory).call(arguments: [:])
        #expect(!listResult.isError)
        let listData = try JSONDecoder().decode(JSONRPCValue.self, from: Data(listResult.text.utf8))
        #expect(listData.objectValue?["totalCount"] == .integer(1))
        let first = try #require(listData.objectValue?["entries"]?.arrayValue?.first?.objectValue)
        #expect(first["originalExists"] == .bool(true))
        #expect(first["displayName"] == .string("Shot 1"))

        let reportResult = try await HistoryReportTool(historyRoot: workspace.directory).call(arguments: [:])
        let reportData = try JSONDecoder().decode(JSONRPCValue.self, from: Data(reportResult.text.utf8))
        #expect(reportData.objectValue?["entryCount"] == .integer(1))
        #expect((reportData.objectValue?["totalBytes"]?.intValue ?? 0) > 128)
    }

    @Test func missingCorruptAndFutureVersionReturnHistoryCorruptWithoutWriting() throws {
        let workspace = try TempWorkspace(prefix: "mcp-history-bad")
        defer { workspace.cleanup() }

        // Missing index must fail cleanly and NOT create index.json.
        do {
            _ = try ReadOnlyHistoryReader.readIndex(at: workspace.directory)
            Issue.record("Expected historyCorrupt for missing index")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
            #expect(error.code.rawValue == "OC-HIST-003")
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: workspace.directory.path)
        #expect(contents.isEmpty)

        // Corrupt JSON must fail without overwriting.
        let indexURL = workspace.directory.appendingPathComponent(HistoryLayout.indexFilename)
        let corruptBytes = Data("{corrupt".utf8)
        try corruptBytes.write(to: indexURL)
        do {
            _ = try ReadOnlyHistoryReader.readIndex(at: workspace.directory)
            Issue.record("Expected historyCorrupt for invalid JSON")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
        }
        #expect(try Data(contentsOf: indexURL) == corruptBytes)

        // Future index version must fail without rewriting.
        let futureIndex = HistoryIndex(version: HistoryLayout.indexVersion + 5, entries: [])
        let futureBytes = try JSONEncoder().encode(futureIndex)
        try futureBytes.write(to: indexURL)
        do {
            _ = try ReadOnlyHistoryReader.readIndex(at: workspace.directory)
            Issue.record("Expected historyCorrupt for future index version")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
        }
        #expect(try Data(contentsOf: indexURL) == futureBytes)
    }
}
