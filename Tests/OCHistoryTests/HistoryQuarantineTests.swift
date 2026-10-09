import Foundation
import TestSupport
import Testing

@testable import OCHistory

@Suite struct HistoryQuarantineTests {
    @Test func rebuildNeverSweepsTheQuarantineDirectory() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        _ = try await store.record(imageDraft())
        // Corrupt every item's metadata so the first rebuild quarantines.
        for url in try FileManager.default.contentsOfDirectory(
            at: historyRoot, includingPropertiesForKeys: [.isDirectoryKey])
        {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard isDirectory, url.lastPathComponent != "quarantine" else { continue }
            try Data("not-json".utf8).write(
                to: url.appendingPathComponent("metadata.json", isDirectory: false), options: .atomic)
        }
        let first = await store.rebuild()
        #expect(first.dropped >= 1)
        let quarantine = historyRoot.appendingPathComponent("quarantine", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: quarantine.path))
        // The second rebuild must not destroy previously quarantined media.
        let second = await store.rebuild()
        #expect(second.dropped == 0)
        #expect(second.orphanedDirectoriesRemoved == 0)
        let rescued = try FileManager.default.contentsOfDirectory(
            at: quarantine, includingPropertiesForKeys: nil)
        #expect(!rescued.isEmpty)
    }
}
