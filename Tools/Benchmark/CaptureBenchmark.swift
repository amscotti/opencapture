import CoreGraphics
import Darwin
import Foundation
import OCBackground
import OCCapture
import OCCore
import OCExport
import OCSettings

/// Pure-pipeline capture benchmarks with machine-readable results.
/// Interactive segments (overlay presentation, release-to-card) need a
/// GUI session and are reported as gui-required, never fabricated.
@main
struct CaptureBenchmark {
    struct Stats: Encodable {
        let runs: Int
        let warmup: Int
        let minMs: Double
        let p50Ms: Double
        let p95Ms: Double
        let maxMs: Double
        let meanMs: Double
        let rssDeltaBytes: Int64
    }

    struct ScenarioResult: Encodable {
        let name: String
        let fixture: String
        let stats: Stats?
        let status: String
    }

    struct Report: Encodable {
        let tool: String
        let hostOS: String
        let arch: String
        let peakRSSBytes: Int64
        let scenarios: [ScenarioResult]
    }

    static func main() async {
        let filter = CommandLine.arguments.dropFirst().first { $0 != "--json" }
        // Fixture preparation for the fixed 3-minute Studio render:
        // writes a synthetic 1080p source movie and prints its path.
        if filter == "studio-fixture-3min" {
            do {
                let url = try await StudioBenchmarkMeasure.synthesizeMovie(seconds: 180, width: 1920, height: 1080)
                let stable = URL(fileURLWithPath: "/tmp/studio-3min-fixture.mp4")
                try? FileManager.default.removeItem(at: stable)
                try FileManager.default.moveItem(at: url, to: stable)
                print(stable.path)
            } catch {
                fputs("fixture synthesis failed: \(error)\n", stderr)
                exit(1)
            }
            return
        }
        let scopes = requestedSuites(for: filter)
        let capture = scopes.contains(.capture) ? await measurePure() : []
        let editor = scopes.contains(.editor) ? EditorBenchmarkMeasure.measureEditor() : []
        let recording = scopes.contains(.recording) ? await RecordingBenchmarkMeasure.measureRecording() : []
        let studio = scopes.contains(.studio) ? await StudioBenchmarkMeasure.measureStudio() : []
        let history = scopes.contains(.history) ? await HistoryBenchmarkMeasure.measureHistory() : []
        emit(
            capture: capture, editor: editor, recording: recording, studio: studio, history: history,
            filter: filter)
    }

    private static func measurePure() async -> [ScenarioResult] {
        measureNamingAndGeometry() + measureEncoders() + measureCompose() + measureInteractive()
            + (await ScrollTextBenchmarkMeasure.measureScrollAndText())
    }

    private static func measureNamingAndGeometry() -> [ScenarioResult] {
        let naming = bench(name: "naming-render", fixture: "10k template renders", runs: 10_000, warmup: 100) {
            _ = NamingTemplates.render(
                ScreenshotTemplate.value,
                context: NamingContext(
                    date: fixtureDate, counter: 7, appName: "Safari", windowTitle: "Docs", customText: "bug"))
        }
        let geometry = bench(
            name: "geometry-classify", fixture: "10k spanning classifications", runs: 10_000, warmup: 100
        ) {
            _ = OCGeometry.classifySelection(fixtureSelection, displays: fixtureDisplays)
        }
        return [naming, geometry]
    }

    private static func measureEncoders() -> [ScenarioResult] {
        let photo = require(renderFixture(width: 1280, height: 720), what: "photo")
        let png = bench(name: "png-encode", fixture: "1280x720 sRGB", runs: 20, warmup: 1) {
            _ = try? ImageEncoder.encode(photo, format: .png, quality: 1)
        }
        let jpeg = bench(name: "jpeg-encode", fixture: "1280x720 sRGB q0.9", runs: 20, warmup: 1) {
            _ = try? ImageEncoder.encode(photo, format: .jpeg, quality: 0.9)
        }
        let heic = bench(name: "heic-encode", fixture: "1280x720 sRGB q0.9", runs: 20, warmup: 1) {
            _ = try? ImageEncoder.encode(photo, format: .heic, quality: 0.9)
        }
        return [png, jpeg, heic]
    }

    private static func measureCompose() -> [ScenarioResult] {
        let window = require(renderFixture(width: 800, height: 600), what: "window")
        let framing = bench(name: "framing-compose", fixture: "800x600 + padding/shadow", runs: 20, warmup: 1) {
            _ = FramingRenderer.compose(base: window, style: .transparentShadowed)
        }
        let tile = require(renderFixture(width: 640, height: 720), what: "tile")
        let left = StitchSource(
            image: tile,
            frameQuartzPoints: CGRect(x: 0, y: 0, width: 640, height: 720), scale: .one)
        let right = StitchSource(
            image: tile,
            frameQuartzPoints: CGRect(x: 640, y: 0, width: 640, height: 720), scale: .one)
        let spanning = SpanningSelection(
            rectPoints: CGRect(x: 0, y: 0, width: 1280, height: 720), displayIDs: [1, 2], outputScale: .one)
        let stitch = bench(name: "area-stitch", fixture: "2x 640x720 tiles", runs: 20, warmup: 1) {
            _ = AreaStitch.stitch(sources: [left, right], selection: spanning)
        }
        let retina = require(renderFixture(width: 2560, height: 1440), what: "retina")
        let downscale = bench(name: "downscale-1x", fixture: "2560x1440 to 1x", runs: 20, warmup: 1) {
            _ = CaptureColor.downscaleTo1x(retina, sourceScale: .retina)
        }
        return [framing, stitch, downscale]
    }

    private static func measureInteractive() -> [ScenarioResult] {
        [
            ScenarioResult(
                name: "overlay-presentation", fixture: "hotkey to first interactive frame, 30 runs",
                stats: nil, status: "gui-required"),
            ScenarioResult(
                name: "release-to-card", fixture: "1280x720 release to usable card",
                stats: nil, status: "gui-required"),
        ]
    }

    private static func emit(
        capture: [ScenarioResult], editor: [ScenarioResult], recording: [ScenarioResult],
        studio: [ScenarioResult], history: [ScenarioResult], filter: String?
    ) {
        let filtered: [ScenarioResult]
        if let filter {
            switch filter {
            case "capture":
                filtered = capture
            case "editor":
                filtered = editor
            case "recording":
                filtered = recording
            case "studio":
                filtered = studio
            case "history":
                filtered = history
            default:
                filtered = (capture + editor + recording + studio + history).filter { $0.name == filter }
                if filtered.isEmpty {
                    fputs("unknown scenario: \(filter)\n", stderr)
                    exit(2)
                }
            }
        } else {
            filtered = capture + editor + recording + studio + history
        }
        let process = ProcessInfo.processInfo
        let report = Report(
            tool: "capture-benchmark",
            hostOS: process.operatingSystemVersionString,
            arch: archName(),
            peakRSSBytes: currentRSSBytes(),
            scenarios: filtered)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
        for result in filtered {
            if let stats = result.stats {
                let rssMB = Double(stats.rssDeltaBytes) / 1_048_576
                fputs(
                    "\(result.name): min=\(format(stats.minMs))ms p50=\(format(stats.p50Ms))ms "
                        + "p95=\(format(stats.p95Ms))ms max=\(format(stats.maxMs))ms "
                        + "rssΔ=\(String(format: "%+.2f", rssMB))MB\n",
                    stderr)
            } else {
                fputs("\(result.name): \(result.status)\n", stderr)
            }
        }
    }

    static func bench(name: String, fixture: String, runs: Int, warmup: Int, work: () -> Void) -> ScenarioResult {
        for _ in 0..<warmup {
            work()
        }
        let rssBefore = currentRSSBytes()
        var samples: [Double] = []
        samples.reserveCapacity(runs)
        for _ in 0..<runs {
            let start = CFAbsoluteTimeGetCurrent()
            work()
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        let rssAfter = currentRSSBytes()
        samples.sort()
        let sum = samples.reduce(0, +)
        let stats = Stats(
            runs: runs, warmup: warmup,
            minMs: samples.first ?? 0,
            p50Ms: percentile(samples, 0.50),
            p95Ms: percentile(samples, 0.95),
            maxMs: samples.last ?? 0,
            meanMs: runs > 0 ? sum / Double(runs) : 0,
            rssDeltaBytes: rssAfter - rssBefore)
        return ScenarioResult(name: name, fixture: fixture, stats: stats, status: "measured")
    }

    static func currentRSSBytes() -> Int64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.resident_size) : 0
    }

    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else {
            return 0
        }
        let index = min(sorted.count - 1, Int((fraction * Double(sorted.count)).rounded(.up)) - 1)
        return sorted[max(index, 0)]
    }

    static func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private static func archName() -> String {
        #if arch(arm64)
            return "arm64"
        #else
            return "unknown"
        #endif
    }

    private static let fixtureDate = Date(timeIntervalSince1970: 1_759_773_845)

    private static let fixtureSelection = CGRect(x: 1400, y: 100, width: 400, height: 300)

    private static let fixtureDisplays = [
        OCDisplayFrame(
            displayID: 1, framePoints: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: .retina),
        OCDisplayFrame(
            displayID: 2, framePoints: CGRect(x: 1512, y: 0, width: 1920, height: 1080), scale: .one),
    ]

    /// Deterministic photo-like fixture: gradients plus shapes so
    /// encoders compress realistic content, fixed in sRGB.
    static func renderFixture(width: Int, height: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        for row in 0..<height {
            let level = CGFloat(row) / CGFloat(height)
            guard
                let color = CGColor(
                    colorSpace: space,
                    components: [level, 1 - level * 0.5, 0.25 + level * 0.5, 1])
            else {
                return nil
            }
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: row, width: width, height: 1))
        }
        guard let accent = CGColor(colorSpace: space, components: [0.9, 0.2, 0.2, 1]) else {
            return nil
        }
        context.setFillColor(accent)
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        return context.makeImage()
    }

    /// Fixtures must exist for results to mean anything; a missing
    /// fixture fails the run loudly instead of benchmarking nothing.
    static func require(_ image: CGImage?, what: String) -> CGImage {
        guard let image else {
            fputs("benchmark fixture missing: \(what)\n", stderr)
            exit(1)
        }
        return image
    }
}

extension CaptureBenchmark {
    private enum SuiteScope {
        case capture
        case editor
        case recording
        case studio
        case history
    }

    private static let recordingScenarios: Set<String> = [
        "composite-frame", "gif-frame-encode", "journal-append-query", "audio-mix-1s",
        "recording-bundle-copy", "recording-10min",
    ]

    private static let editorScenarios: Set<String> = [
        "editor-open-4k", "editor-rerender", "editor-tile-20k", "editor-background-compose",
        "editor-bg-shadow-compose", "editor-pan-zoom-8k",
    ]

    private static let studioScenarios: Set<String> = [
        "studio-graph-frame", "studio-graph-proxy", "studio-smart-zoom",
        "studio-scrub-long", "studio-scrub-frame", "studio-export-short",
        "studio-export-effects", "studio-export-3min",
    ]

    private static let historyScenarios: Set<String> = [
        "history-thumbnail-png", "history-load-and-report",
    ]

    private static func requestedSuites(for filter: String?) -> Set<SuiteScope> {
        guard let filter else {
            return [.capture, .editor, .recording, .studio, .history]
        }
        switch filter {
        case "capture":
            return [.capture]
        case "editor":
            return [.editor]
        case "recording":
            return [.recording]
        case "studio":
            return [.studio]
        case "history":
            return [.history]
        default:
            if editorScenarios.contains(filter) || filter.hasPrefix("editor-") {
                return [.editor]
            }
            if recordingScenarios.contains(filter) || filter.hasPrefix("recording-") {
                return [.recording]
            }
            if studioScenarios.contains(filter) || filter.hasPrefix("studio-") {
                return [.studio]
            }
            if historyScenarios.contains(filter) || filter.hasPrefix("history-") {
                return [.history]
            }
            return [.capture]
        }
    }
}

private enum ScreenshotTemplate {
    static let value = "Screenshot {date} {time} {app} {counter}"
}
