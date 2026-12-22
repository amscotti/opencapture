import AVFoundation
import CoreMedia
import Foundation
import OCBackground
import OCCore
import OCExport
import OCRecording
import OCStudio
import TestSupport
import Testing

/// End-to-end export proof: a synthetic flat movie becomes a Studio
/// project and exports playable files at each documented preset
/// canvas size. Encoder sessions serialize through `EncoderGate`.
@Suite struct StudioExportTests {
    /// Writes a tiny playable movie (10 frames, 320x240, 30fps).
    private func syntheticMovie() async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-export-\(UUID().uuidString).mp4")
        let writer = MP4FileWriter()
        try writer.start(url: url, width: 320, height: 240, frameRate: .fps30, codec: .h264)
        for index in 0..<10 {
            guard
                let pixels = PixelBufferConvert.solid(
                    width: 320, height: 240, red: UInt8(index * 20), green: 100, blue: 100)
            else {
                Issue.record("synthetic buffer failed")
                return url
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
        return url
    }

    @Test func threePresetsExportAtDocumentedSizes() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-export-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("flat.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            let revision = try StudioExportRevision.capture(
                document: loaded.document, packageURL: package)
            let cases: [StudioExportPreset] = [.landscape, .square, .vertical]
            for preset in cases {
                let output = root.appendingPathComponent("\(preset.id).mp4")
                try await StudioRenderer.export(revision: revision, preset: preset, outputURL: output)
                let info = try await MovieProbe.probe(url: output)
                #expect(info.pixelWidth == preset.width)
                #expect(info.pixelHeight == preset.height)
                #expect(info.durationSeconds > 0)
                #expect(info.byteCount > 0)
            }
        }
    }

    @Test func cancelledExportRemovesPartials() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-cancel-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("flat.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            let revision = try StudioExportRevision.capture(
                document: loaded.document, packageURL: package)
            let output = root.appendingPathComponent("cancelled.mp4")
            await #expect(throws: OCError.self) {
                try await StudioRenderer.export(
                    revision: revision, preset: .landscape, outputURL: output,
                    isCancelled: { true })
            }
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test func failedExportKeepsPreviousDestinationIntact() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-keep-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("flat.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            let revision = try StudioExportRevision.capture(
                document: loaded.document, packageURL: package)
            let output = root.appendingPathComponent("previous.mp4")
            let sentinel = Data("previous good export".utf8)
            try sentinel.write(to: output)

            await #expect(throws: OCError.self) {
                try await StudioRenderer.export(
                    revision: revision, preset: .landscape, outputURL: output,
                    isCancelled: { true })
            }
            #expect(try Data(contentsOf: output) == sentinel, "a failed export must never destroy the previous file")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(!leftovers.contains { $0.contains("studio-export-") }, "staging must be cleaned up")
        }
    }

    @Test func successfulExportAtomicallyReplacesDestination() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-replace-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("flat.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            let revision = try StudioExportRevision.capture(
                document: loaded.document, packageURL: package)
            let output = root.appendingPathComponent("twice.mp4")
            try Data("stale".utf8).write(to: output)

            try await StudioRenderer.export(revision: revision, preset: .landscape, outputURL: output)
            let info = try await MovieProbe.probe(url: output)
            #expect(info.pixelWidth == StudioExportPreset.landscape.width)
            #expect(info.durationSeconds > 0)
        }
    }

    @Test func sourceSizeWithBackgroundKeepsBackgroundCanvas() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-bg-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("flat.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            var document = loaded.document
            document.background = StudioBackgroundDecisions(
                style: BackgroundStyle(
                    fill: .color(red: 0, green: 0, blue: 1, alpha: 1), padding: 24,
                    alignment: .center, aspect: .content,
                    contentCornerRadius: 0, shadowRadius: 0, shadowOpacity: 0, shadowOffsetY: 0))
            let revision = try StudioExportRevision.capture(document: document, packageURL: package)
            let output = root.appendingPathComponent("bg.mp4")

            try await StudioRenderer.export(revision: revision, preset: .sourceSize, outputURL: output)
            let info = try await MovieProbe.probe(url: output)
            // Source-size output follows the background canvas (VED-06
            // + VED-07): the frame is larger than the bare source and
            // is not squashed back onto the source dimensions.
            #expect(info.pixelWidth > 320, "background padding must grow the source-size canvas")
            #expect(info.pixelHeight > 240)
        }
    }

    @Test func oversizedPaddedBackgroundRejectsBeforeEncoder() async throws {
        try await EncoderGate.run {
            let movie = try await syntheticMovie()
            defer { try? FileManager.default.removeItem(at: movie) }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-oversized-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("oversized.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            var doc = loaded.document
            doc.background = StudioBackgroundDecisions(
                style: BackgroundStyle(fill: .color(red: 0, green: 0, blue: 0, alpha: 1), padding: 2000))
            let revision = try StudioExportRevision.capture(document: doc, packageURL: package)
            let out = root.appendingPathComponent("too-big.mp4")
            await #expect(throws: OCError.self) {
                try await StudioRenderer.export(revision: revision, preset: .sourceSize, outputURL: out)
            }
        }
    }

    @Test func mixedSpeedSegmentsExportMatchesExpectedDurationWithinOneFrame() async throws {
        try await EncoderGate.run {
            // 90 frames @ 30fps = 3.0s source movie.
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-mixed-speed-\(UUID().uuidString).mp4")
            let writer = MP4FileWriter()
            try writer.start(url: url, width: 160, height: 120, frameRate: .fps30, codec: .h264)
            for index in 0..<90 {
                guard
                    let pixels = PixelBufferConvert.solid(
                        width: 160, height: 120, red: UInt8((index * 3) % 255), green: 80, blue: 120)
                else {
                    Issue.record("synthetic buffer failed")
                    return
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
            defer { try? FileManager.default.removeItem(at: url) }

            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-mixed-speed-proj-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let package = root.appendingPathComponent("mixed.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: url, packageURL: package)
            var doc = loaded.document
            // 1.0s @ 1x (=1.0s) + 1.0s @ 2x (=0.5s) + 1.0s @ 0.5x (=2.0s) => 3.5s total.
            doc.segments = [
                StudioSegment(sourceStart: 0, sourceEnd: 1.0, rate: 1.0),
                StudioSegment(sourceStart: 1.0, sourceEnd: 2.0, rate: 2.0),
                StudioSegment(sourceStart: 2.0, sourceEnd: 3.0, rate: 0.5),
            ]
            let expectedDuration = StudioTimeMap.duration(segments: doc.segments)
            #expect(abs(expectedDuration - 3.5) < 0.001)
            let revision = try StudioExportRevision.capture(document: doc, packageURL: package)
            let output = root.appendingPathComponent("mixed-out.mp4")
            try await StudioRenderer.export(revision: revision, preset: .sourceSize, outputURL: output)
            let probed = try await MovieProbe.probe(url: output)
            let oneFrame = 1.0 / 30.0
            #expect(
                abs(probed.durationSeconds - expectedDuration) <= oneFrame + 0.001,
                "expected \(expectedDuration)s ±1 frame, got \(probed.durationSeconds)s")
        }
    }
}
