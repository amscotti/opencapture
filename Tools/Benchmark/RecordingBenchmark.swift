import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCRecording

/// Recording benchmarks: deterministic pipeline segments (frame
/// compositing, GIF frame encode, journal append/query, audio mix).
/// The 10-minute §5.10 stability/A/V run needs a GUI session with
/// capture permission and is reported as gui-required, never
/// fabricated.
enum RecordingBenchmarkMeasure {
    static func measureRecording() async -> [CaptureBenchmark.ScenarioResult] {
        let bundle = await measureBundleCopy()
        return measureComposite() + measureGIF() + measureJournal() + measureMix() + bundle
            + measureInteractive()
    }

    /// One composited output frame: 1280×720 screen plus camera
    /// bubble, cursor, click, and key caption from the journal.
    private static func measureComposite() -> [CaptureBenchmark.ScenarioResult] {
        let screen = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 1280, height: 720), what: "composite-screen")
        let camera = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 320, height: 240), what: "composite-camera")
        var journal = EventJournal()
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 1.0, x: 640, y: 360))
        _ = journal.append(
            JournalEvent(kind: .click, outputTime: 1.0, x: 640, y: 360, button: 0, clickCount: 1))
        _ = journal.append(
            JournalEvent(kind: .key, outputTime: 1.0, keyLabel: "⌘C", keyIsShortcut: true))
        let moment = FrameMoment(journal: journal, time: 1.1)
        let decisions = FlattenedDecisions(keysVisible: true, camera: CameraEditDecision())
        let size = CGSize(width: 1280, height: 720)
        let composite = CaptureBenchmark.bench(
            name: "composite-frame", fixture: "1280x720 + camera/cursor/click/keys",
            runs: 20, warmup: 2
        ) {
            _ = RecordingCompositor.composite(
                screen: screen, moment: moment, cameraFrame: camera,
                decisions: decisions, outputSize: size)
        }
        return [composite]
    }

    /// Ten-frame 640×360 GIF encode through the shipping session
    /// (ADR-0008 envelope path).
    private static func measureGIF() -> [CaptureBenchmark.ScenarioResult] {
        let frame = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 640, height: 360), what: "gif-frame")
        let encode = CaptureBenchmark.bench(
            name: "gif-frame-encode", fixture: "10x 640x360 frames to GIF",
            runs: 5, warmup: 1
        ) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "bench-\(UUID().uuidString).gif")
            do {
                let session = try GIFEncodeSession(url: url, loopCount: 0)
                for _ in 0..<10 {
                    try session.append(frame, delay: 0.1)
                }
                try session.finish()
            } catch {
                fputs("benchmark gif encode failed\n", stderr)
                exit(1)
            }
            try? FileManager.default.removeItem(at: url)
        }
        return [encode]
    }

    /// Journal append of 10k mixed events plus overlay queries
    /// (cursor/clicks/keys at one frame time).
    private static func measureJournal() -> [CaptureBenchmark.ScenarioResult] {
        let append = CaptureBenchmark.bench(
            name: "journal-append-query", fixture: "10k events + 3 overlay queries",
            runs: 5, warmup: 1
        ) {
            var journal = EventJournal()
            for index in 0..<10_000 {
                let time = Double(index) / 30
                let kind: JournalEventKind =
                    switch index % 4 {
                    case 0: .cursor
                    case 1: .click
                    case 2: .key
                    default: .camera
                    }
                _ = journal.append(
                    JournalEvent(
                        kind: kind, outputTime: time, x: 100, y: 100,
                        keyLabel: "a", keyIsShortcut: false))
            }
            _ = journal.cursor(at: 300)
            _ = journal.clicks(before: 300, window: RecordingCompositor.clickWindow)
            _ = journal.keys(before: 300, window: RecordingCompositor.keyWindow)
        }
        return [append]
    }

    /// One-second 48 kHz stereo mix (mic + system with gains) plus
    /// mute-span application and mono downmix.
    private static func measureMix() -> [CaptureBenchmark.ScenarioResult] {
        let length = 48_000
        let mic = [Array(repeating: Float(0.3), count: length), Array(repeating: Float(0.2), count: length)]
        let system = [Array(repeating: Float(0.1), count: length), Array(repeating: Float(0.1), count: length)]
        let mix = CaptureBenchmark.bench(
            name: "audio-mix-1s", fixture: "48k stereo mix + mute spans + mono",
            runs: 10, warmup: 1
        ) {
            let muted = AudioSampleMath.applyMuteSpans(
                mic, sampleRate: AudioSampleMath.mixSampleRate, spans: [(start: 0.1, end: 0.2)])
            let mixed = AudioSampleMath.mix(
                mic: muted, system: system, micGain: 1, systemGain: 0.8)
            _ = AudioSampleMath.toMono(mixed)
        }
        return [mix]
    }

    private static func measureBundleCopy() async -> [CaptureBenchmark.ScenarioResult] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bench-bundle-\(UUID().uuidString)", isDirectory: true)
        let staged = root.appendingPathComponent("take.staging", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
            try Data(count: 5 * 1024 * 1024).write(
                to: staged.appendingPathComponent(SourceBundleLayout.screenTrack))
            try Data(#"{"startedAt":"2026-12-22T00:00:00Z"}"#.utf8).write(
                to: staged.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            try Data(#"{"version":1}"#.utf8).write(
                to: staged.appendingPathComponent(SourceBundleLayout.manifestFilename))
        } catch {
            return [
                CaptureBenchmark.ScenarioResult(
                    name: "recording-bundle-copy", fixture: "5MB .staging commitBundle",
                    stats: nil, status: "failed: \(error)")
            ]
        }
        let result = await StudioBenchmarkMeasure.benchAsync(
            name: "recording-bundle-copy", fixture: "5MB .staging commitBundle",
            runs: 10, warmup: 1
        ) {
            let dest = root.appendingPathComponent("out-\(UUID().uuidString).ocrec", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dest) }
            try await RecordingFinalizer.commitBundle(staged: staged, destination: dest)
        }
        return [result]
    }

    private static func measureInteractive() -> [CaptureBenchmark.ScenarioResult] {
        [
            CaptureBenchmark.ScenarioResult(
                name: "recording-10min",
                fixture: "1080p60 10min + flash/tone A/V offset",
                stats: nil, status: "gui-required")
        ]
    }
}
