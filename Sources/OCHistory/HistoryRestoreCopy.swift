import Foundation
import OCCore

/// Same-volume restore publication for files and self-contained projects.
/// Existing user-owned exports are never overwritten by restore (HIST-02).
enum HistoryRestoreCopy {
    private enum Item: Equatable {
        case directory
        case file(bytes: Int)
    }

    static func publish(source: URL, to destination: URL) throws {
        let manager = FileManager()
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).rehydrate-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: staged) }
        do {
            let expected = try inventory(at: source)
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: source, to: staged)
            guard try inventory(at: staged) == expected else {
                throw OCError(code: .fileCommitFailed, details: ["reason": "rehydrate-size-mismatch"])
            }
            // Renaming a verified sibling is atomic. Unlike replacement,
            // it refuses a destination created by somebody else mid-copy.
            try manager.moveItem(at: staged, to: destination)
        } catch let error as OCError {
            throw error
        } catch {
            throw OCError(code: .fileCommitFailed, details: ["underlying": String(describing: error)])
        }
    }

    private static func inventory(at url: URL) throws -> [String: Item] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try item(at: url, keys: keys)
        guard root == .directory else {
            return ["": root]
        }
        var result: [String: Item] = ["": root]
        try appendChildren(of: url, relativePath: "", keys: keys, to: &result)
        let containsFiles = result.values.contains { value in
            if case .file = value { return true }
            return false
        }
        guard containsFiles else {
            throw OCError(code: .historyCorrupt, details: ["reason": "empty-project"])
        }
        return result
    }

    private static func appendChildren(
        of directory: URL, relativePath prefix: String, keys: Set<URLResourceKey>, to result: inout [String: Item]
    ) throws {
        let children = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys))
        for child in children {
            let value = try item(at: child, keys: keys)
            let path = prefix.isEmpty ? child.lastPathComponent : prefix + "/" + child.lastPathComponent
            result[path] = value
            if value == .directory {
                try appendChildren(of: child, relativePath: path, keys: keys, to: &result)
            }
        }
    }

    private static func item(at url: URL, keys: Set<URLResourceKey>) throws -> Item {
        let values = try url.resourceValues(forKeys: keys)
        guard values.isSymbolicLink != true else {
            throw OCError(code: .historyCorrupt, details: ["reason": "linked-original"])
        }
        if values.isDirectory == true {
            return .directory
        }
        guard values.isRegularFile == true, let bytes = values.fileSize else {
            throw OCError(code: .historyCorrupt, details: ["reason": "invalid-original"])
        }
        return .file(bytes: bytes)
    }
}
