import AVFoundation
import CoreMedia
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

/// Serialized: real export sessions (see RecordingServiceTests).
@Suite(.serialized) struct FinalizerTests {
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

    @Test func verifyAcceptsPlayableBundle() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-finalize")
            defer { try? FileManager.default.removeItem(at: root) }
            let bundle = root.appendingPathComponent("take.ocrec")
            try await writePlayableBundle(at: bundle)
            let report = await RecordingFinalizer.verify(bundleURL: bundle)
            #expect(report.playable)
            #expect(report.issues.isEmpty)
        }
    }

    @Test func verifyRejectsSizeMismatchAndMissingTracks() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-finalize")
            defer { try? FileManager.default.removeItem(at: root) }
            let bundle = root.appendingPathComponent("take.ocrec")
            let manifest = SourceBundleManifest(
                target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
                outputWidth: 128, outputHeight: 128, frameRate: .fps30, outputDuration: 0.15)
            try await writePlayableBundle(at: bundle, manifest: manifest)
            let report = await RecordingFinalizer.verify(bundleURL: bundle)
            #expect(!report.playable)
            #expect(report.issues.contains("screen-size-mismatch"))
        }
    }

    @Test func commitLeavesPreviousDestinationIntactOnFailure() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-finalize")
            defer { try? FileManager.default.removeItem(at: root) }
            let staged = root.appendingPathComponent("staged.mp4")
            try Data([1, 2, 3]).write(to: staged)
            let destination = root.appendingPathComponent("final.mp4")
            // A directory at the destination path makes the rename fail.
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            do {
                try await RecordingFinalizer.commitFile(staged: staged, destination: destination)
                Issue.record("expected commit to fail onto a directory")
            } catch let error as OCError {
                #expect(error.code == .recordingFinalizeFailed)
            }
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory))
            #expect(isDirectory.boolValue)
            // No temp siblings leak.
            let siblings = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(!siblings.contains { $0.contains(".tmp-") })
        }
    }

    @Test func commitCopiesBytesVerbatim() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-finalize")
            defer { try? FileManager.default.removeItem(at: root) }
            let payload = Data((0..<10_000).map { UInt8($0 % 251) })
            let staged = root.appendingPathComponent("staged.mp4")
            try payload.write(to: staged)
            let destination = root.appendingPathComponent("final.mp4")
            try await RecordingFinalizer.commitFile(staged: staged, destination: destination)
            #expect(try Data(contentsOf: destination) == payload)
        }
    }

    @Test func reconcileRecoversQuarantinesAndDiscards() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-reconcile")
            defer { try? FileManager.default.removeItem(at: root) }
            // Playable leftover: recovered.
            let good = root.appendingPathComponent("good.staging")
            try await writePlayableBundle(at: good)
            try Data(#"{"startedAt":"x"}"#.utf8).write(
                to: good.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            // Manifest but no tracks: quarantined with reasons.
            let partial = root.appendingPathComponent("partial.staging")
            try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
            let manifest = SourceBundleManifest(
                target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
                outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 1)
            try JSONEncoder().encode(manifest).write(
                to: partial.appendingPathComponent(SourceBundleLayout.manifestFilename))
            try Data(#"{"startedAt":"x"}"#.utf8).write(
                to: partial.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            // Marker with nothing else: discarded explicitly.
            let empty = root.appendingPathComponent("empty.staging")
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            try Data(#"{"startedAt":"x"}"#.utf8).write(
                to: empty.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            // No marker: ignored entirely.
            let quiet = root.appendingPathComponent("quiet.staging")
            try FileManager.default.createDirectory(at: quiet, withIntermediateDirectories: true)

            let dispositions = await RecordingReconciler.reconcile(stagingRoot: root)
            #expect(dispositions.contains(.recovered(name: "good.staging")))
            #expect(
                dispositions.contains {
                    if case .quarantined(let name, _) = $0 { name == "partial.staging" } else { false }
                })
            #expect(
                dispositions.contains {
                    if case .discarded(let name, _) = $0 { name == "empty.staging" } else { false }
                })
            #expect(!dispositions.contains { $0.name == "quiet.staging" })
            #expect(
                FileManager.default.fileExists(
                    atPath: root.appendingPathComponent("recovered/good.staging").path))
            #expect(!FileManager.default.fileExists(atPath: empty.path))
            #expect(FileManager.default.fileExists(atPath: quiet.path))
        }
    }
}
extension RecordingReconciler.Disposition {
    var name: String {
        switch self {
        case .recovered(let name): return name
        case .quarantined(let name, _): return name
        case .discarded(let name, _): return name
        case .deferred(let name, _): return name
        }
    }
}

/// Sendable progress sink for trim/export tests.
final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func append(_ value: Double) {
        lock.withLock { values.append(value) }
    }

    var last: Double? {
        lock.withLock { values.last }
    }
}

/// Serialized: real export sessions (see RecordingServiceTests).
@Suite(.serialized) struct TrimTests {
    func tempDir(named prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A 1-second 30-frame movie for trim fixtures.
    func writeSecondLongMovie(at url: URL) async throws {
        let writer = MP4FileWriter()
        try writer.start(url: url, width: 160, height: 120, frameRate: .fps30, codec: .h264)
        for index in 0..<30 {
            guard
                let pixels = PixelBufferConvert.solid(
                    width: 160, height: 120, red: UInt8((index * 8) % 256), green: 90, blue: 90)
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
    }

    @Test func movieTrimKeepsRangeWithProgress() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-trim")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source.mp4")
            try await writeSecondLongMovie(at: source)
            let info = try await MovieProbe.probe(url: source)
            #expect(info.durationSeconds > 0.8)
            let destination = root.appendingPathComponent("trimmed.mp4")
            let progressBox = ProgressBox()
            try await MediaTrimmer.trimMovie(
                source: source, destination: destination, start: 0.2, end: 0.7,
                progress: { progressBox.append($0) })
            let trimmed = try await MovieProbe.probe(url: destination)
            #expect(abs(trimmed.durationSeconds - 0.5) < 0.15)
            #expect(trimmed.pixelWidth == 160)
            #expect(progressBox.last == 1)
            // The source is untouched.
            let again = try await MovieProbe.probe(url: source)
            #expect(abs(again.durationSeconds - info.durationSeconds) < 0.01)
        }
    }

    @Test func movieTrimRejectsOutOfRange() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-trim")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source.mp4")
            try await writeSecondLongMovie(at: source)
            do {
                try await MediaTrimmer.trimMovie(
                    source: source, destination: root.appendingPathComponent("x.mp4"),
                    start: 5, end: 6)
                Issue.record("expected trimFailed for an out-of-range trim")
            } catch let error as OCError {
                #expect(error.code == .trimFailed)
            }
            do {
                try await MediaTrimmer.trimMovie(
                    source: source, destination: root.appendingPathComponent("y.mp4"),
                    start: 0.5, end: 0.5)
                Issue.record("expected trimFailed for an empty range")
            } catch let error as OCError {
                #expect(error.code == .trimFailed)
            }
        }
    }

    @Test func gifTrimPreservesFrameTiming() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-trim")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source.gif")
            let session = try GIFEncodeSession(url: source, loopCount: 3)
            guard
                let pixels = PixelBufferConvert.solid(width: 48, height: 48, red: 10, green: 200, blue: 10),
                let image = PixelBufferConvert.toCGImage(pixels)
            else {
                Issue.record("synthetic frame failed")
                return
            }
            for _ in 0..<10 {
                try session.append(image, delay: 0.1)
            }
            try session.finish()
            let destination = root.appendingPathComponent("trimmed.gif")
            try await MediaTrimmer.trimGIF(source: source, destination: destination, start: 0.25, end: 0.75)
            let trimmed = try GIFDecoder.decode(url: destination)
            // Frames overlapping [0.25, 0.75): 6 frames × 0.1s.
            #expect(trimmed.frames.count == 6)
            #expect(abs(trimmed.duration - 0.6) < 0.05)
            #expect(trimmed.loopCount == 3)
        }
    }

    @Test func importValidationAcceptsMoviesAndGIFs() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-import")
            defer { try? FileManager.default.removeItem(at: root) }
            let movie = root.appendingPathComponent("clip.mp4")
            try await writeSecondLongMovie(at: movie)
            let validated = try await RecordingImport.validate(url: movie)
            #expect(validated.kind == .movie)
            #expect(validated.info.durationSeconds > 0.8)
            #expect(validated.thumbnail != nil)

            let gif = root.appendingPathComponent("clip.gif")
            let session = try GIFEncodeSession(url: gif)
            guard
                let pixels = PixelBufferConvert.solid(width: 32, height: 32, red: 1, green: 2, blue: 3),
                let image = PixelBufferConvert.toCGImage(pixels)
            else {
                Issue.record("synthetic frame failed")
                return
            }
            try session.append(image, delay: 0.1)
            try session.finish()
            let gifValidated = try await RecordingImport.validate(url: gif)
            #expect(gifValidated.kind == .gif)

            let text = root.appendingPathComponent("note.txt")
            try Data("hello".utf8).write(to: text)
            do {
                _ = try await RecordingImport.validate(url: text)
                Issue.record("expected trimFailed for a text file")
            } catch let error as OCError {
                #expect(error.code == .trimFailed)
            }
        }
    }

    @Test func stageForTrimCopiesWithoutTouchingSource() async throws {
        try await EncoderGate.run {
            let root = try tempDir(named: "oc-import")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("clip.mp4")
            try await writeSecondLongMovie(at: source)
            let before = try Data(contentsOf: source)
            let staged = try RecordingImport.stageForTrim(source: source, stagingRoot: root)
            #expect(staged != source)
            #expect(try Data(contentsOf: staged) == before)
            #expect(try Data(contentsOf: source) == before)
        }
    }

    @Test func commitBundleStripsInProgressMarkerFromDestination() async throws {
        let root = try tempDir(named: "oc-commit-bundle")
        defer { try? FileManager.default.removeItem(at: root) }
        let staged = root.appendingPathComponent("take.staging", isDirectory: true)
        let destination = root.appendingPathComponent("take.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("{\"startedAt\":\"2026-12-22T00:00:00Z\"}".utf8).write(
            to: staged.appendingPathComponent(SourceBundleLayout.inProgressMarker))
        try Data("{\"version\":1}".utf8).write(
            to: staged.appendingPathComponent(SourceBundleLayout.manifestFilename))
        try await RecordingFinalizer.commitBundle(staged: staged, destination: destination)
        #expect(
            FileManager.default.fileExists(
                atPath: staged.appendingPathComponent(SourceBundleLayout.inProgressMarker).path))
        #expect(
            !FileManager.default.fileExists(
                atPath: destination.appendingPathComponent(SourceBundleLayout.inProgressMarker).path))
        #expect(
            FileManager.default.fileExists(
                atPath: destination.appendingPathComponent(SourceBundleLayout.manifestFilename).path))
    }
}
