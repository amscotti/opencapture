import AVFoundation
import CoreMedia
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

/// Serialized: reconciliation fixtures sharing the encoder gate.
@Suite(.serialized) struct ReconcileDispositionTests {
    func tempDir(named prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A minimal playable bundle: real 5-frame screen track plus a
    /// matching manifest and journal.
    func writePlayableBundle(at bundleURL: URL, manifest: SourceBundleManifest? = nil) async throws {
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let writer = MP4FileWriter()
        let screenURL = bundleURL.appendingPathComponent(SourceBundleLayout.screenTrack)
        try writer.start(url: screenURL, width: 64, height: 64, frameRate: .fps30, codec: .h264)
        for index in 0..<5 {
            guard
                let pixels = PixelBufferConvert.solid(
                    width: 64, height: 64, red: UInt8(index * 30), green: 80, blue: 80)
            else {
                continue
            }
            var attempts = 0
            while !writer.append(pixels, at: CMTime(value: Int64(index * 20), timescale: 600)) {
                attempts += 1
                if attempts > 200 || writer.hasFailed {
                    break
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        _ = try await writer.finish()
        let resolved =
            manifest
            ?? SourceBundleManifest(
                target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
                outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 0.15)
        try JSONEncoder().encode(resolved).write(
            to: bundleURL.appendingPathComponent(SourceBundleLayout.manifestFilename))
        try JSONEncoder().encode(EventJournalDocument()).write(
            to: bundleURL.appendingPathComponent(SourceBundleLayout.journalFilename))
    }

    @Test func reconcileQuarantinesMediaWhenManifestMissing() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-reconcile")
            defer { try? FileManager.default.removeItem(at: root) }
            // Complete screen track but no manifest: writers finish
            // before the manifest write, so this is the crash window.
            // The media must be quarantined, never deleted.
            let bundle = root.appendingPathComponent("mangled.staging")
            try await writePlayableBundle(at: bundle)
            try FileManager.default.removeItem(
                at: bundle.appendingPathComponent(SourceBundleLayout.manifestFilename))
            try Data(#"{"startedAt":"x"}"#.utf8).write(
                to: bundle.appendingPathComponent(SourceBundleLayout.inProgressMarker))

            let dispositions = await RecordingReconciler.reconcile(stagingRoot: root)
            #expect(
                dispositions.contains {
                    if case .quarantined(let name, let reason) = $0 {
                        name == "mangled.staging" && reason == "no-manifest"
                    } else {
                        false
                    }
                })
            #expect(
                FileManager.default.fileExists(
                    atPath: root.appendingPathComponent("quarantine/mangled.staging")
                        .appendingPathComponent(SourceBundleLayout.screenTrack).path),
                "complete media must survive a missing manifest")
        }
    }

    @Test func reconcileSweepsOnlyStaleMarkerlessStaging() async throws {
        let root = try tempDir(named: "oc-reconcile")
        defer { try? FileManager.default.removeItem(at: root) }
        let stale = root.appendingPathComponent("stale.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data([1]).write(to: stale.appendingPathComponent("bundle.dat"))
        // Backdate the stale leftover past the sweep threshold.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: stale.path)
        let fresh = root.appendingPathComponent("fresh.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)

        let dispositions = await RecordingReconciler.reconcile(stagingRoot: root)
        #expect(
            dispositions.contains {
                if case .discarded(let name, let reason) = $0 {
                    name == "stale.staging" && reason == "stale-staging"
                } else {
                    false
                }
            })
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(
            FileManager.default.fileExists(atPath: fresh.path),
            "a fresh marker-less staging may belong to an in-flight commit")
    }

    @Test func sweepPartialCommitsRemovesTmpLeftovers() async throws {
        let root = try tempDir(named: "oc-sweep")
        defer { try? FileManager.default.removeItem(at: root) }
        let partialDir = root.appendingPathComponent("recording-1.ocrec.tmp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let partialFile = root.appendingPathComponent("clip.mp4.tmp-\(UUID().uuidString)")
        try Data([1]).write(to: partialFile)
        let committed = root.appendingPathComponent("recording-2.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: committed, withIntermediateDirectories: true)

        await RecordingReconciler.sweepPartialCommits(retainedRoot: root)
        #expect(!FileManager.default.fileExists(atPath: partialDir.path))
        #expect(!FileManager.default.fileExists(atPath: partialFile.path))
        #expect(FileManager.default.fileExists(atPath: committed.path))
    }

    @Test func failedRecoveryMoveIsReportedAsDeferredAndKeepsMedia() async throws {
        let root = try tempDir(named: "oc-recovery-deferred")
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("interrupted.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data([1]).write(to: staging.appendingPathComponent(SourceBundleLayout.inProgressMarker))
        let bytes = Data([1, 2, 3])
        try bytes.write(to: staging.appendingPathComponent(SourceBundleLayout.screenTrack))
        try Data("blocked".utf8).write(to: root.appendingPathComponent("quarantine"))
        let dispositions = await RecordingReconciler.reconcile(stagingRoot: root)
        #expect(dispositions == [.deferred(name: "interrupted.staging", reason: "move-failed")])
        #expect(try Data(contentsOf: staging.appendingPathComponent(SourceBundleLayout.screenTrack)) == bytes)
    }

    @Test func existingQuarantinedRecordingIsNeverReplacedByAnotherTake() async throws {
        let root = try tempDir(named: "oc-recovery-collision")
        defer { try? FileManager.default.removeItem(at: root) }
        let prior = root.appendingPathComponent("quarantine/same.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: prior, withIntermediateDirectories: true)
        try Data("prior".utf8).write(to: prior.appendingPathComponent(SourceBundleLayout.screenTrack))
        let next = root.appendingPathComponent("same.staging", isDirectory: true)
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try Data([1]).write(to: next.appendingPathComponent(SourceBundleLayout.inProgressMarker))
        try Data("next".utf8).write(to: next.appendingPathComponent(SourceBundleLayout.screenTrack))
        _ = await RecordingReconciler.reconcile(stagingRoot: root)
        #expect(
            try Data(contentsOf: prior.appendingPathComponent(SourceBundleLayout.screenTrack)) == Data("prior".utf8))
        let survivors = try FileManager.default.contentsOfDirectory(atPath: prior.deletingLastPathComponent().path)
        #expect(survivors.count == 2)
    }

    @Test func reconcileSweepsStaleFlattenedFilesOnly() async throws {
        let root = try tempDir(named: "oc-reconcile-flat")
        defer { try? FileManager.default.removeItem(at: root) }
        let staleFlat = root.appendingPathComponent("old.flattened.mp4")
        let freshFlat = root.appendingPathComponent("fresh.flattened.mp4")
        try Data([1, 2]).write(to: staleFlat)
        try Data([3, 4]).write(to: freshFlat)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: staleFlat.path)
        let dispositions = await RecordingReconciler.reconcile(stagingRoot: root)
        #expect(dispositions.contains(.discarded(name: "old.flattened.mp4", reason: "stale-flattened")))
        #expect(!FileManager.default.fileExists(atPath: staleFlat.path))
        #expect(FileManager.default.fileExists(atPath: freshFlat.path))
    }

    @Test func recoveredBundlesListAndCommitCleansStaging() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-recover-commit")
            defer { try? FileManager.default.removeItem(at: root) }
            let staging = root.appendingPathComponent("take.staging", isDirectory: true)
            let retainedRoot = root.appendingPathComponent("retained", isDirectory: true)
            try await writePlayableBundle(at: staging)
            try Data(#"{"startedAt":"x"}"#.utf8).write(
                to: staging.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            _ = await RecordingReconciler.reconcile(stagingRoot: root)
            let recovered = RecordingReconciler.recoveredBundles(stagingRoot: root)
            #expect(recovered.count == 1)
            let committed = try await RecordingReconciler.commitRecoveredBundle(
                at: recovered[0], retainedRoot: retainedRoot)
            #expect(committed.pathExtension == SourceBundleLayout.bundleExtension)
            #expect(FileManager.default.fileExists(atPath: committed.path))
            #expect(RecordingReconciler.recoveredBundles(stagingRoot: root).isEmpty)
        }
    }

    @Test func clearInactiveStagingSkipsWhenRecordingActiveAndClearsWhenIdle() throws {
        let root = try tempDir(named: "oc-clear-staging")
        defer { try? FileManager.default.removeItem(at: root) }
        let liveStage = root.appendingPathComponent("take.staging", isDirectory: true)
        let flattened = root.appendingPathComponent("clip.flattened.mp4")
        let quarantine = root.appendingPathComponent("quarantine", isDirectory: true)
        try FileManager.default.createDirectory(at: liveStage, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: true)
        try Data("mp4".utf8).write(to: flattened)
        #expect(RecordingReconciler.clearInactiveStaging(stagingRoot: root, isRecordingActive: true) == 0)
        #expect(FileManager.default.fileExists(atPath: liveStage.path))
        #expect(RecordingReconciler.clearInactiveStaging(stagingRoot: root, isRecordingActive: false) == 3)
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        #expect(remaining.isEmpty)
    }
}
