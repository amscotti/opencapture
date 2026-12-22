import Foundation
import OCCore

/// Per-invocation temporary directory cleaned up when the scope exits.
/// Never writes under `OCPaths.default()`.
public struct TempWorkspace: Sendable {
    public let directory: URL

    public init(prefix: String = "opencapture-mcp") throws {
        let name = "\(prefix)-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
    }

    public func fileURL(named name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    public func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Writes bytes to a sibling staging file and atomically swaps into place.
    public static func writeAtomically(_ data: Data, to destination: URL, overwrite: Bool) throws {
        let fileManager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if !overwrite, fileManager.fileExists(atPath: destination.path) {
            throw MCPProtocolError.invalidParams("Output already exists (pass overwrite: true to replace)")
        }
        let staging = parent.appendingPathComponent(".\(destination.lastPathComponent).staging-\(UUID().uuidString)")
        do {
            try data.write(to: staging, options: .atomic)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
            } else {
                try fileManager.moveItem(at: staging, to: destination)
            }
        } catch let error as MCPProtocolError {
            try? fileManager.removeItem(at: staging)
            throw error
        } catch {
            try? fileManager.removeItem(at: staging)
            throw OCError(code: .fileCommitFailed, details: ["reason": String(describing: error)])
        }
    }
}
