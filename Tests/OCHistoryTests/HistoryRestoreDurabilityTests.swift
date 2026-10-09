import Foundation
import OCCore
import OCHistory
import TestSupport
import Testing

@Suite struct HistoryRestoreDurabilityTests {
    @Test func packageRestorePreservesNestedAssets() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let original = root.appendingPathComponent("document.ocproj", isDirectory: true)
        let assets = original.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data("manifest".utf8).write(to: original.appendingPathComponent("manifest.json"))
        let pixels = Data(repeating: 42, count: 2048)
        try pixels.write(to: assets.appendingPathComponent("base.png"))
        let export = root.appendingPathComponent("restored.ocproj", isDirectory: true)
        let draft = HistoryDraft(
            kind: .project, displayName: "document", filename: "document.ocproj",
            asset: .project(sourceURL: original, thumbnailData: Data("thumb".utf8)),
            exportedPath: export.path)
        let entry = try await store.record(draft)
        let restored: URL
        do {
            restored = try await store.rehydrate(id: entry.id)
        } catch let error as OCError {
            Issue.record("HIST-02 restore diagnostics: \(error.details)")
            return
        }
        #expect(try Data(contentsOf: restored.appendingPathComponent("manifest.json")) == Data("manifest".utf8))
        #expect(try Data(contentsOf: restored.appendingPathComponent("assets/base.png")) == pixels)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(!leftovers.contains { $0.contains(".rehydrate-") })
    }
}
