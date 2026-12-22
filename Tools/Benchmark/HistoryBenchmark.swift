import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCHistory

/// History store and thumbnail benchmarks: PNG thumbnail downscale/encode
/// and cold index load plus storage report on a 50-entry store.
enum HistoryBenchmarkMeasure {
    static func measureHistory() async -> [CaptureBenchmark.ScenarioResult] {
        let thumb = measureThumbnail()
        let loadReport = await measureLoadAndReport()
        return [thumb, loadReport]
    }

    private static func measureThumbnail() -> CaptureBenchmark.ScenarioResult {
        let source = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 1280, height: 720), what: "history-source")
        return CaptureBenchmark.bench(
            name: "history-thumbnail-png", fixture: "1280x720 sRGB to thumbnail PNG",
            runs: 20, warmup: 2
        ) {
            _ = try? HistoryThumbnail.pngData(for: source)
        }
    }

    private static func measureLoadAndReport() async -> CaptureBenchmark.ScenarioResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bench-history-\(UUID().uuidString)", isDirectory: true)
        let temp = root.appendingPathComponent("Temp", isDirectory: true)
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let image = CaptureBenchmark.renderFixture(width: 640, height: 360),
            let png = try? ImageEncoder.encode(image, format: .png, quality: 1).data
        else {
            return CaptureBenchmark.ScenarioResult(
                name: "history-load-and-report", fixture: "50-entry HistoryStore load + storageReport",
                stats: nil, status: "failed: fixture")
        }
        let files = JournaledFileStore(root: temp)
        let seedStore = HistoryStore(root: historyRoot, files: files, retention: .oneMonth)
        for index in 0..<50 {
            let draft = HistoryDraft(
                kind: .screenshot, captureKind: .area,
                displayName: "Capture \(index)", filename: "capture-\(index).png",
                sourceApp: "OpenCapture",
                asset: .image(data: png, image: image))
            _ = try? await seedStore.record(draft)
        }
        return await StudioBenchmarkMeasure.benchAsync(
            name: "history-load-and-report", fixture: "50-entry HistoryStore load + storageReport",
            runs: 10, warmup: 1
        ) {
            let store = HistoryStore(root: historyRoot, files: files, retention: .oneMonth)
            _ = await store.load()
            _ = await store.storageReport()
        }
    }
}
