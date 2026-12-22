import Foundation
import OCCore
import OCStudio
import Testing

@Suite struct StudioManifestFuzzTests {
    @Test func mutatedStudioManifestsFailCleanlyNeverTrap() throws {
        // Deterministic byte-mutation fuzz over a saved Studio
        // manifest: every mutant opens or throws OCError — never
        // traps, hangs, or rewrites the stored bytes on a failed load.
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("fuzz.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        _ = try StudioStore.save(document: document(), packageURL: package, appVersion: "0.0-test")
        let manifestURL = package.appendingPathComponent("manifest.json", isDirectory: false)
        let pristine = try Data(contentsOf: manifestURL)
        var rng = StudioFuzzRNG(seed: 0x57E0_F00D)
        for iteration in 0..<64 {
            var mutant = pristine
            let hits = 1 + Int(rng.next() % 3)
            for _ in 0..<hits {
                let index = Int(rng.next() % UInt64(mutant.count))
                mutant[index] = UInt8(rng.next() % 256)
            }
            try mutant.write(to: manifestURL)
            do {
                _ = try StudioStore.open(packageURL: package)
            } catch is OCError {
                #expect(
                    try Data(contentsOf: manifestURL) == mutant,
                    "failed open rewrote the manifest (iteration \(iteration))")
            } catch {
                Issue.record("non-OCError from mutant \(iteration): \(error)")
            }
        }
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-fuzz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func document() -> StudioProjectDocument {
        StudioProjectDocument(
            source: StudioSource(
                kind: .bundle, files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 1280, height: 720, duration: 10, frameRate: 30),
            segments: [
                StudioSegment(sourceStart: 0, sourceEnd: 4, rate: 2.0),
                StudioSegment(sourceStart: 4, sourceEnd: 10, rate: 0.5),
            ],
            zoom: StudioZoomTrack(keys: [StudioZoomKey(time: 1, centerX: 0.5, centerY: 0.5, scale: 2)]),
            audio: StudioAudioMix(speedMode: .timePitch))
    }

    private func stageSources(packageURL: URL) throws {
        let sources = packageURL.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data("fake-screen".utf8).write(to: sources.appendingPathComponent("screen.mp4"))
        let journal = try JSONEncoder().encode(FuzzJournalDocument())
        try journal.write(to: sources.appendingPathComponent("events.json"))
    }

    private struct FuzzJournalDocument: Codable {
        var version = 1
        var events: [String] = []
    }
}

/// SplitMix64: deterministic PRNG for the Studio fuzz. Fixed seed,
/// no entropy, stable across runs and machines.
private struct StudioFuzzRNG {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixer = state
        mixer = (mixer ^ (mixer >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixer = (mixer ^ (mixer >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixer ^ (mixer >> 31)
    }
}
