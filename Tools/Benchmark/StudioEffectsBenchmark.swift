import Foundation
import OCBackground
import OCCore
import OCRecording
import OCStudio

extension StudioBenchmarkMeasure {
    /// Self-contained 2s 1080p multi-effect export (background + cursor +
    /// zoom + 4x motion blur) so release Studio export throughput and
    /// optimizations are measured out of the box without OC_STUDIO_FIXTURE.
    static func measureMultiEffectExport() async -> CaptureBenchmark.ScenarioResult {
        guard let fixture = await makeMultiEffectFixture() else {
            return CaptureBenchmark.ScenarioResult(
                name: "studio-export-effects", fixture: "2s 1080p multi-effect export",
                stats: nil, status: "failed: fixture synthesis")
        }
        defer { try? FileManager.default.removeItem(at: fixture.cleanupDir) }
        let report = StudioHardware.probe(codec: StudioExportPreset.landscape.codec)
        return await benchAsync(
            name: "studio-export-effects",
            fixture: "2s 1080p + background/cursor/zoom/4x-blur codec=\(StudioExportPreset.landscape.codec.rawValue) "
                + "backend=\(report.backend.rawValue)",
            runs: 2, warmup: 1
        ) {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-effects-out-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: output) }
            let revision = StudioExportRevision(
                document: fixture.document, packageURL: fixture.package, journal: fixture.journal)
            try await StudioRenderer.export(revision: revision, preset: .landscape, outputURL: output)
        }
    }

    private struct MultiEffectFixture {
        let document: StudioProjectDocument
        let package: URL
        let journal: EventJournal
        let cleanupDir: URL
    }

    private static func makeMultiEffectFixture() async -> MultiEffectFixture? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-fx-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let movie = try await synthesizeMovie(seconds: 2, width: 1920, height: 1080)
            let package = dir.appendingPathComponent("fx.ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            try? FileManager.default.removeItem(at: movie)
            var doc = loaded.document
            doc.background = StudioBackgroundDecisions(
                style: BackgroundStyle(
                    fill: .library(designID: "linear-dusk"), padding: 48,
                    contentCornerRadius: 12, shadowRadius: 20, shadowOpacity: 0.4, shadowOffsetY: 8))
            doc.zoom = StudioZoomTrack(keys: [
                StudioZoomKey(time: 0, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
                StudioZoomKey(time: 1, centerX: 0.4, centerY: 0.4, scale: 1.8, origin: .manual),
                StudioZoomKey(time: 2, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
            ])
            doc.blur = MotionBlurSettings(intensity: 0.6, maxSamples: 4)
            var journal = EventJournal()
            for step in 0..<60 {
                let time = Double(step) / 30.0
                _ = journal.append(
                    JournalEvent(kind: .cursor, outputTime: time, x: 400 + Double(step * 15), y: 540))
            }
            return MultiEffectFixture(document: doc, package: package, journal: journal, cleanupDir: dir)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
    }
}
