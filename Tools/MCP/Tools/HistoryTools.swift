import Foundation
import OCCore
import OCHistory

/// Strictly read-only `HistoryIndex` reader using `NSFileCoordinator`.
/// Never instantiates `HistoryStore` (which calls `rebuild()`/`pruneIfDue()`).
public enum ReadOnlyHistoryReader {
    public static func readIndex(at historyRoot: URL) throws -> HistoryIndex {
        let indexURL = historyRoot.appendingPathComponent(HistoryLayout.indexFilename, isDirectory: false)
        var coordinationError: NSError?
        var readData: Data?
        var innerError: Error?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: indexURL, options: [.withoutChanges], error: &coordinationError) { url in
            do {
                readData = try Data(contentsOf: url)
            } catch {
                innerError = error
            }
        }
        if coordinationError != nil || innerError != nil {
            throw OCError(code: .historyCorrupt, details: ["reason": "index-unreadable"])
        }
        guard let data = readData else {
            throw OCError(code: .historyCorrupt, details: ["reason": "index-missing"])
        }
        let stored: HistoryIndex
        do {
            stored = try JSONDecoder().decode(HistoryIndex.self, from: data)
        } catch {
            throw OCError(code: .historyCorrupt, details: ["reason": "index-invalid"])
        }
        guard stored.version <= HistoryLayout.indexVersion else {
            throw OCError(
                code: .historyCorrupt,
                details: ["reason": "index-unsupported-version", "version": String(stored.version)])
        }
        return stored
    }

    public static func directoryBytes(at root: URL) -> Int64 {
        let fileManager = FileManager.default
        guard
            let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles])
        else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true,
                let size = values.fileSize
            else {
                continue
            }
            total += Int64(size)
        }
        return total
    }
}

public struct HistoryListTool: MCPToolHandler {
    private let historyRoot: URL

    public init(historyRoot: URL) {
        self.historyRoot = historyRoot
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "history_list",
            description: "Lists OpenCapture history entries read-only from index.json (requires --allow-history).",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "kind": .object([
                        "type": .string("string"),
                        "enum": .array(HistoryItemKind.allCases.map { .string($0.rawValue) }),
                    ]),
                    "page": .object(["type": .string("integer")]),
                    "pageSize": .object(["type": .string("integer")]),
                ]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        let kindRaw = try MCPArgumentHelpers.optionalString(arguments, "kind")
        let kindFilter: HistoryItemKind?
        if let kindRaw {
            guard let parsed = HistoryItemKind(rawValue: kindRaw) else {
                throw MCPProtocolError.invalidParams("Invalid history kind: \(kindRaw)")
            }
            kindFilter = parsed
        } else {
            kindFilter = nil
        }
        let page = try MCPArgumentHelpers.optionalInt(arguments, "page") ?? 0
        let pageSize = try MCPArgumentHelpers.optionalInt(arguments, "pageSize") ?? 50
        guard page >= 0 else {
            throw MCPProtocolError.invalidParams("page must be non-negative")
        }
        guard pageSize >= 1, pageSize <= 200 else {
            throw MCPProtocolError.invalidParams("pageSize must be between 1 and 200")
        }

        let index = try ReadOnlyHistoryReader.readIndex(at: historyRoot)
        let filtered = kindFilter == nil ? index.entries : index.entries.filter { $0.kind == kindFilter }
        let start = page * pageSize
        let slice: ArraySlice<HistoryEntry> =
            start < filtered.count ? filtered[start..<min(start + pageSize, filtered.count)] : []
        let formatter = ISO8601DateFormatter()
        let fileManager = FileManager.default
        let items: [JSONRPCValue] = slice.map { entry in
            let originalURL =
                historyRoot
                .appendingPathComponent(entry.id.uuidString, isDirectory: true)
                .appendingPathComponent(entry.originalRelativePath)
            var dict: [String: JSONRPCValue] = [
                "id": .string(entry.id.uuidString),
                "kind": .string(entry.kind.rawValue),
                "capturedAt": .string(formatter.string(from: entry.capturedAt)),
                "pixelWidth": .integer(Int64(entry.pixelWidth)),
                "pixelHeight": .integer(Int64(entry.pixelHeight)),
                "byteCount": .integer(Int64(entry.byteCount)),
                "displayName": .string(entry.displayName),
                "originalExists": .bool(fileManager.fileExists(atPath: originalURL.path)),
            ]
            if let exported = entry.exportedPath {
                dict["exportedPath"] = .string(exported)
            }
            if let sourceApp = entry.sourceApp {
                dict["sourceApp"] = .string(sourceApp)
            }
            if let duration = entry.durationSeconds {
                dict["durationSeconds"] = .number(duration)
            }
            return .object(dict)
        }
        return .json(
            .object([
                "entries": .array(items),
                "totalCount": .integer(Int64(filtered.count)),
            ]))
    }
}

public struct HistoryReportTool: MCPToolHandler {
    private let historyRoot: URL

    public init(historyRoot: URL) {
        self.historyRoot = historyRoot
    }

    public var definition: MCPToolDefinition {
        MCPToolDefinition(
            name: "history_report",
            description:
                "Returns read-only storage and index summary for OpenCapture history (requires --allow-history).",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([:]),
            ]))
    }

    public func call(arguments: [String: JSONRPCValue]) async throws -> MCPToolResult {
        _ = arguments
        let index = try ReadOnlyHistoryReader.readIndex(at: historyRoot)
        let totalBytes = ReadOnlyHistoryReader.directoryBytes(at: historyRoot)
        let formatter = ISO8601DateFormatter()
        var payload: [String: JSONRPCValue] = [
            "entryCount": .integer(Int64(index.entries.count)),
            "totalBytes": .integer(totalBytes),
            "indexVersion": .integer(Int64(index.version)),
        ]
        if let oldest = index.entries.map(\.capturedAt).min() {
            payload["oldestCapturedAt"] = .string(formatter.string(from: oldest))
        }
        if let newest = index.entries.map(\.capturedAt).max() {
            payload["newestCapturedAt"] = .string(formatter.string(from: newest))
        }
        return .json(.object(payload))
    }
}
