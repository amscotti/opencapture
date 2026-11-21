import Foundation
import OCCore
import Testing

/// Disk-full behavior against a real full volume. The volume must be
/// prepared by Tools/probe-disk-full.sh (tiny dmg, sentinel file,
/// remainder filled); without OC_DISKFULL_VOLUME the suite is skipped
/// rather than reporting a vacuous pass.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OC_DISKFULL_VOLUME"] != nil))
struct DiskFullTests {
    static var volume: URL? {
        ProcessInfo.processInfo.environment["OC_DISKFULL_VOLUME"].map { URL(fileURLWithPath: $0) }
    }

    @Test func stagingOnFullVolumeThrowsStageFailed() async throws {
        let volume = try #require(Self.volume)
        let store = JournaledFileStore(root: volume.appendingPathComponent("oc-stage", isDirectory: true))
        do {
            _ = try await store.stage(filename: "shot.png", data: Data(repeating: 0xAB, count: 1_000_000))
            Issue.record("stage on a full volume unexpectedly succeeded")
        } catch let error as OCError {
            #expect(error.code == .fileStageFailed)
        }
    }

    @Test func commitOnFullVolumeKeepsPriorFileIntact() async throws {
        let volume = try #require(Self.volume)
        let sentinel = volume.appendingPathComponent("prior.txt", isDirectory: false)
        let pristine = try Data(contentsOf: sentinel)
        // Stage on roomy tmp, commit onto the full volume.
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("oc-diskfull-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = JournaledFileStore(root: scratch)
        let staged = try await store.stage(filename: "prior.txt", data: Data(repeating: 0xCD, count: 1_000_000))
        do {
            try await store.commit(staged, to: sentinel)
            Issue.record("commit onto a full volume unexpectedly succeeded")
        } catch let error as OCError {
            #expect(error.code == .fileCommitFailed)
        }
        #expect(try Data(contentsOf: sentinel) == pristine, "failed commit altered the prior file")
    }
}
