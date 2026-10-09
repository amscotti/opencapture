import Foundation
import OCCore
import TestSupport
import Testing

@Suite struct FileStoreTests {
    @Test func stageCommitRoundTrip() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))

        let staged = try await store.stage(filename: "shot.png", data: Data([1, 2, 3, 4]))
        #expect(FileManager.default.fileExists(atPath: staged.fileURL.path))

        let destination = root.appendingPathComponent("Exports/shot.png", isDirectory: false)
        try await store.commit(staged, to: destination)
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: destination) == Data([1, 2, 3, 4]))
        #expect(!FileManager.default.fileExists(atPath: staged.fileURL.path))
        #expect(await store.activeLeases().isEmpty)
    }

    @Test func commitAtomicallyReplacesExistingFile() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let destination = root.appendingPathComponent("shot.png", isDirectory: false)
        try Data([9, 9]).write(to: destination)
        let staged = try await store.stage(filename: "shot.png", data: Data([7, 7, 7]))
        try await store.commit(staged, to: destination)
        #expect(try Data(contentsOf: destination) == Data([7, 7, 7]))
    }

    @Test func stageFileCopiesWithoutMovingSource() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let source = root.appendingPathComponent("clip.mp4", isDirectory: false)
        try Data([5, 6, 7, 8]).write(to: source)

        let staged = try await store.stageFile(filename: "Clip.mp4", at: source)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(try Data(contentsOf: staged.fileURL) == Data([5, 6, 7, 8]))
        #expect(await store.activeLeases().count == 1)

        let destination = root.appendingPathComponent("Exports/Clip.mp4", isDirectory: false)
        try await store.commit(staged, to: destination)
        #expect(try Data(contentsOf: destination) == Data([5, 6, 7, 8]))
        #expect(await store.activeLeases().isEmpty)
    }

    @Test func stageFileRejectsMissingSource() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        await #expect(throws: OCError.self) {
            try await store.stageFile(
                filename: "Clip.mp4", at: root.appendingPathComponent("missing.mp4"))
        }
    }

    @Test func commitOfUnknownLeaseFailsWithoutSideEffects() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let foreign = StagedFile(
            id: UUID(),
            fileURL: root.appendingPathComponent("foreign.staging", isDirectory: false),
            filename: "foreign.png",
            createdAt: Date()
        )
        let destination = root.appendingPathComponent("out.png", isDirectory: false)
        await #expect(throws: OCError.self) {
            try await store.commit(foreign, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func commitOfMissingPayloadReportsNotFound() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let staged = try await store.stage(filename: "shot.png", data: Data([1]))
        try FileManager.default.removeItem(at: staged.fileURL)
        do {
            try await store.commit(staged, to: root.appendingPathComponent("out.png", isDirectory: false))
            Issue.record("commit of a deleted stage must throw")
        } catch let error as OCError {
            #expect(error.code == .fileNotFound)
            #expect(error.description == "OC-FILE-003")
        }
    }

    @Test func cancelReleasesLeaseWithoutPublishing() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let staged = try await store.stage(filename: "shot.png", data: Data([1, 2]))
        await store.cancel(staged)
        #expect(!FileManager.default.fileExists(atPath: staged.fileURL.path))
        #expect(await store.activeLeases().isEmpty)
    }

    @Test func journalSurvivesAcrossInstances() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }

        let first = JournaledFileStore(root: root)
        let staged = try await first.stage(filename: "shot.png", data: Data([5]))

        let second = JournaledFileStore(root: root)
        #expect(await second.activeLeases() == [staged])
    }

    @Test func reconcileRemovesAbandonedStages() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let leased = try await store.stage(filename: "kept.png", data: Data([1]))
        let abandoned = root.appendingPathComponent("abandoned.staging", isDirectory: false)
        try Data([2]).write(to: abandoned)

        let removed = await store.reconcileAbandonedStages()
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(await store.activeLeases() == [leased])
    }

    @Test func reconcileDropsJournalEntriesWithMissingPayloads() async throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let staged = try await store.stage(filename: "shot.png", data: Data([1]))
        try FileManager.default.removeItem(at: staged.fileURL)
        let removed = await store.reconcileAbandonedStages()
        #expect(removed == 1)
        #expect(await store.activeLeases().isEmpty)
    }

    @Test func reconcileNeverRemovesDirectoryStages() async throws {
        // Recording source bundles stage as `<uuid>.staging`
        // directories in Temp. A journal-less directory must never be
        // deleted by the file store's reconciliation: doing so has
        // destroyed stranded-but-complete recordings.
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let store = JournaledFileStore(root: root)

        let bundle = root.appendingPathComponent("recording.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data([9]).write(to: bundle.appendingPathComponent("screen.mp4"))
        let abandonedFile = root.appendingPathComponent("abandoned.staging", isDirectory: false)
        try Data([2]).write(to: abandonedFile)

        let removed = await store.reconcileAbandonedStages()
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: abandonedFile.path))
        #expect(
            FileManager.default.fileExists(
                atPath: bundle.appendingPathComponent("screen.mp4").path),
            "a directory stage must survive journal reconciliation")
    }

    @Test func uncreatableStagingRootThrowsTypedStageFailure() async throws {
        // Deterministic stand-in for a full volume: the staging root
        // sits under a regular file, so directory creation fails and
        // the failure must surface as OCError.fileStageFailed.
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let blocker = root.appendingPathComponent("blocker", isDirectory: false)
        try Data([1]).write(to: blocker)
        let store = JournaledFileStore(
            root: blocker.appendingPathComponent("Temp", isDirectory: true))
        do {
            _ = try await store.stage(filename: "shot.png", data: Data([1, 2, 3]))
            Issue.record("stage under an uncreatable root unexpectedly succeeded")
        } catch let error as OCError {
            #expect(error.code == .fileStageFailed)
        }
    }
}
