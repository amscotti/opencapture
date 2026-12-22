import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCBackground
import OCCore
import OCExport
import OCRecording
import OCStudio

/// Studio benchmarks: render-graph frames (full + proxy), smart-zoom
/// generation, generator-backed scrub, and end-to-end exports. The
/// fixed 3-minute §5.10 render runs when `OC_STUDIO_FIXTURE` points
/// at a prepared source movie; otherwise it reports
/// `reviewer-measured` with the preparation steps, never fabricated.
enum StudioBenchmarkMeasure {
    static func measureStudio() async -> [CaptureBenchmark.ScenarioResult] {
        measureGraph() + measureZoom() + measureLongProject() + (await measureScrubAndExport())
    }

    // MARK: - Graph microbench

    /// Full 1080p graph frame: overlays + zoom + background + 4-sample
    /// blur over a synthetic fixture.
    private static func measureGraph() -> [CaptureBenchmark.ScenarioResult] {
        let screen = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 1920, height: 1080), what: "studio-screen")
        let (document, journal) = graphFixture()
        let inputs = StudioFrameInputs(
            document: document, timelineTime: 30, journal: journal,
            screenFrame: { _ in screen })
        let full = CaptureBenchmark.bench(
            name: "studio-graph-frame", fixture: "1080p zoom+background+4x blur",
            runs: 20, warmup: 2
        ) {
            _ = StudioRenderGraph.render(inputs)
        }
        var proxyInputs = inputs
        proxyInputs.proxyScale = 0.5
        let proxy = CaptureBenchmark.bench(
            name: "studio-graph-proxy", fixture: "1080p graph at 0.5 proxy",
            runs: 20, warmup: 2
        ) {
            _ = StudioRenderGraph.render(proxyInputs)
        }
        return [full, proxy]
    }

    private static func graphFixture() -> (StudioProjectDocument, EventJournal) {
        var document = StudioProjectDocument(
            source: StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 1920, height: 720, duration: 60, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 60)],
            zoom: StudioZoomTrack(keys: [
                StudioZoomKey(time: 29, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
                StudioZoomKey(time: 31, centerX: 0.5, centerY: 0.5, scale: 2, origin: .manual),
            ]),
            background: StudioBackgroundDecisions(
                style: BackgroundStyle(
                    fill: .library(designID: "linear-dusk"), padding: 48)),
            blur: MotionBlurSettings(intensity: 0.8, maxSamples: 4))
        document.camera = CameraEditDecision()
        var journal = EventJournal()
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 30, x: 960, y: 540))
        return (document, journal)
    }

    // MARK: - Smart zoom

    /// Generation over a 10k-event journal (cursor path + clicks).
    private static func measureZoom() -> [CaptureBenchmark.ScenarioResult] {
        var events: [JournalEvent] = []
        for index in 0..<10_000 {
            let time = Double(index) / 30
            events.append(JournalEvent(kind: .cursor, outputTime: time, x: Double(index % 1920), y: 540))
            if index % 300 == 0 {
                events.append(
                    JournalEvent(
                        kind: .click, outputTime: time, x: Double(index % 1920), y: 540,
                        button: 1, clickCount: 1))
            }
        }
        let segments = [StudioSegment(sourceStart: 0, sourceEnd: 340)]
        let zoom = CaptureBenchmark.bench(
            name: "studio-smart-zoom", fixture: "10k events + clicks",
            runs: 5, warmup: 1
        ) {
            let mapped = SmartZoomGenerator.mapEvents(events, segments: segments)
            _ = SmartZoomGenerator.generate(
                events: mapped, duration: 340, sourceWidth: 1920, sourceHeight: 1080)
        }
        return [zoom]
    }

    // MARK: - Scrub + export over a synthetic movie

    private static func measureScrubAndExport() async -> [CaptureBenchmark.ScenarioResult] {
        let movie: URL
        do {
            movie = try await synthesizeMovie(seconds: 2, width: 1280, height: 720)
        } catch {
            fputs("benchmark studio movie synthesis failed\n", stderr)
            exit(1)
        }
        defer { try? FileManager.default.removeItem(at: movie) }
        let project = await StudioScrubProject.make(movie: movie)
        let document = project.document
        let journal = project.journal
        let screenURL = project.screenURL
        let package = project.package
        defer { try? FileManager.default.removeItem(at: package) }
        let scrub = bench(
            name: "studio-scrub-frame", fixture: "720p generator + graph",
            runs: 20, warmup: 2
        ) {
            let time = Double.random(in: 0..<2)
            let inputs = StudioFrameInputs(
                document: document, timelineTime: time, journal: journal,
                screenFrame: { source in StudioPreviewService.frameAt(url: screenURL, time: source) },
                proxyScale: 0.5)
            _ = StudioRenderGraph.render(inputs)
        }
        let short = await benchAsync(
            name: "studio-export-short", fixture: "2s 720p flat project to landscape",
            runs: 2, warmup: 0
        ) {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-bench-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: output) }
            let revision = try StudioExportRevision.capture(document: document, packageURL: package)
            try await StudioRenderer.export(
                revision: revision, preset: .landscape, outputURL: output)
        }
        let effects = await measureMultiEffectExport()
        return [scrub, short, effects, await measureFixedThreeMinute()]
    }

    /// Fixed 3-minute §5.10 render: exports `OC_STUDIO_FIXTURE`
    /// (a prepared source movie) through trim/zoom/background/blur
    /// to landscape, recording the encoder backend. Without the
    /// fixture the scenario reports `reviewer-measured`.
    private static func measureFixedThreeMinute() async -> CaptureBenchmark.ScenarioResult {
        guard let path = ProcessInfo.processInfo.environment["OC_STUDIO_FIXTURE"] else {
            return CaptureBenchmark.ScenarioResult(
                name: "studio-export-3min",
                fixture: "3min 1080p + background/cursor/zoom/blur to landscape",
                stats: nil,
                status: "reviewer-measured: set OC_STUDIO_FIXTURE to a prepared 1080p source movie")
        }
        let movie = URL(fileURLWithPath: path)
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-3min-\(UUID().uuidString).ocproj", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: package) }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-3min-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        do {
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            var document = loaded.document
            document.background = StudioBackgroundDecisions(
                style: BackgroundStyle(
                    fill: .library(designID: "linear-dusk"), padding: 48))
            document.zoom = StudioZoomTrack(keys: [
                StudioZoomKey(time: 0, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
                StudioZoomKey(time: 90, centerX: 0.5, centerY: 0.5, scale: 1.8, origin: .manual),
                StudioZoomKey(time: 180, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
            ])
            document.blur = MotionBlurSettings(intensity: 0.5, maxSamples: 4)
            let revision = try StudioExportRevision.capture(document: document, packageURL: package)
            let report = StudioHardware.probe(codec: StudioExportPreset.landscape.codec)
            let rssBefore = CaptureBenchmark.currentRSSBytes()
            let start = CFAbsoluteTimeGetCurrent()
            try await StudioRenderer.export(
                revision: revision, preset: .landscape, outputURL: output)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            let rssAfter = CaptureBenchmark.currentRSSBytes()
            let stats = CaptureBenchmark.Stats(
                runs: 1, warmup: 0, minMs: elapsed, p50Ms: elapsed, p95Ms: elapsed,
                maxMs: elapsed, meanMs: elapsed, rssDeltaBytes: rssAfter - rssBefore)
            return CaptureBenchmark.ScenarioResult(
                name: "studio-export-3min",
                fixture: "3min 1080p codec=\(StudioExportPreset.landscape.codec.rawValue) "
                    + "backend=\(report.backend.rawValue)",
                stats: stats, status: "measured")
        } catch {
            return CaptureBenchmark.ScenarioResult(
                name: "studio-export-3min", fixture: "3min 1080p render",
                stats: nil, status: "failed: \(error)")
        }
    }

    // MARK: - Fixture synthesis

    /// Writes a synthetic photo-like movie (gradient frames with a
    /// moving bar so encoders compress realistic content).
    static func synthesizeMovie(seconds: Int, width: Int, height: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-fixture-\(UUID().uuidString).mp4")
        let writer = MP4FileWriter()
        try writer.start(url: url, width: width, height: height, frameRate: .fps30, codec: .h264)
        let frames = seconds * 30
        for index in 0..<frames {
            guard
                let image = fixtureFrame(index: index, frames: frames, width: width, height: height),
                let pixels = PixelBufferConvert.toPixelBuffer(image)
            else {
                writer.cancel()
                throw OCError(code: .studioRenderFailed, details: ["reason": "fixture-frame"])
            }
            let time = CMTime(value: Int64(index) * 20, timescale: 600)
            var appended = false
            for _ in 0..<600 {
                if writer.append(pixels, at: time) {
                    appended = true
                    break
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            if !appended {
                writer.cancel()
                throw OCError(code: .studioRenderFailed, details: ["reason": "fixture-append"])
            }
        }
        _ = try await writer.finish()
        return url
    }

    private static func fixtureFrame(index: Int, frames: Int, width: Int, height: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let progress = CGFloat(index) / CGFloat(max(frames, 1))
        context.setFillColor(CGColor(red: 0.1 + 0.2 * progress, green: 0.3, blue: 0.6 - 0.2 * progress, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let barX = progress * CGFloat(width - 60)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: barX, y: 0, width: 60, height: CGFloat(height)))
        return context.makeImage()
    }

    // MARK: - Async bench

    private static func bench(
        name: String, fixture: String, runs: Int, warmup: Int, work: () -> Void
    ) -> CaptureBenchmark.ScenarioResult {
        CaptureBenchmark.bench(name: name, fixture: fixture, runs: runs, warmup: warmup, work: work)
    }

    static func benchAsync(
        name: String, fixture: String, runs: Int, warmup: Int, work: () async throws -> Void
    ) async -> CaptureBenchmark.ScenarioResult {
        for _ in 0..<warmup {
            try? await work()
        }
        var samples: [Double] = []
        samples.reserveCapacity(runs)
        let rssBefore = CaptureBenchmark.currentRSSBytes()
        for _ in 0..<runs {
            let start = CFAbsoluteTimeGetCurrent()
            do {
                try await work()
            } catch {
                return CaptureBenchmark.ScenarioResult(
                    name: name, fixture: fixture, stats: nil, status: "failed: \(error)")
            }
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        let rssAfter = CaptureBenchmark.currentRSSBytes()
        samples.sort()
        let stats = CaptureBenchmark.Stats(
            runs: runs, warmup: warmup,
            minMs: samples.first ?? 0,
            p50Ms: CaptureBenchmark.percentile(samples, 0.50),
            p95Ms: CaptureBenchmark.percentile(samples, 0.95),
            maxMs: samples.last ?? 0,
            meanMs: runs > 0 ? samples.reduce(0, +) / Double(runs) : 0,
            rssDeltaBytes: rssAfter - rssBefore)
        return CaptureBenchmark.ScenarioResult(name: name, fixture: fixture, stats: stats, status: "measured")
    }
}

/// Synthetic flat project for the scrub/export benchmarks.
struct StudioScrubProject {
    var document: StudioProjectDocument
    var journal: EventJournal
    var screenURL: URL
    var package: URL

    static func make(movie: URL) async -> StudioScrubProject {
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-bench-\(UUID().uuidString).ocproj", isDirectory: true)
        let loaded: LoadedStudioProject
        do {
            loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
        } catch {
            fputs("benchmark studio project creation failed\n", stderr)
            exit(1)
        }
        var document = loaded.document
        document.background = StudioBackgroundDecisions(
            style: BackgroundStyle(
                fill: .library(designID: "linear-dusk"), padding: 24))
        document.zoom = StudioZoomTrack(keys: [
            StudioZoomKey(time: 0, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
            StudioZoomKey(time: 2, centerX: 0.5, centerY: 0.5, scale: 1.5, origin: .manual),
        ])
        let journal = (try? loaded.loadJournal()) ?? EventJournal(document: EventJournalDocument(events: []))
        let screenURL = loaded.sourceURL(name: document.source.files.screen)
        return StudioScrubProject(document: document, journal: journal, screenURL: screenURL, package: package)
    }
}

extension StudioBenchmarkMeasure {
    // MARK: - Long-project scrub

    /// Seek into a 30-minute project: the scrub path slices a bounded
    /// journal window and proxy-renders one frame. The full 54k-event
    /// journal stays in memory; per-seek work must not scale with it.
    private static func measureLongProject() -> [CaptureBenchmark.ScenarioResult] {
        var events: [JournalEvent] = []
        events.reserveCapacity(54_000)
        for index in 0..<54_000 {
            let time = Double(index) / 30
            events.append(JournalEvent(kind: .cursor, outputTime: time, x: Double(index % 1920), y: 540))
        }
        var document = StudioProjectDocument(
            source: StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 1920, height: 1080, duration: 1800, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 1800)])
        document.camera = CameraEditDecision()
        let screen = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 960, height: 540), what: "studio-long-screen")
        let scrub = CaptureBenchmark.bench(
            name: "studio-scrub-long", fixture: "30min 54k-event journal, proxy seek",
            runs: 20, warmup: 2
        ) {
            let time = Double.random(in: 1700..<1800)
            let slice = StudioRenderGraph.windowedEvents(events, at: time)
            let inputs = StudioFrameInputs(
                document: document, timelineTime: time,
                journal: EventJournal(document: EventJournalDocument(events: slice)),
                screenFrame: { _ in screen },
                proxyScale: 0.5)
            _ = StudioRenderGraph.render(inputs)
        }
        return [scrub]
    }
}
