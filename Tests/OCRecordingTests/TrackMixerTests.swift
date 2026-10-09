import AVFoundation
import Foundation
import OCCore
import Testing

@testable import OCRecording

/// Hole-aware mic placement (REC-04/10, plan §5.11): muted samples are
/// never written to the retained track, so the mixer must map output
/// time past each mute hole. The fixture is a position ramp — every
/// sample's value is its own file-frame index — so placement errors of
/// even one mute-duration read as the wrong values, not just as drift.
@Suite struct TrackMixerTests {
    private let rate = 48_000.0

    /// Mono CAF whose sample values are `frame / rate` (0…~1).
    private func rampFile(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mixer-ramp-\(UUID().uuidString).caf")
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false))
        let file = try AVAudioFile(
            forWriting: url, settings: format.settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        let totalFrames = AVAudioFrameCount(seconds * rate)
        let chunkFrames = 4800
        var written = 0
        while written < Int(totalFrames) {
            let count = min(chunkFrames, Int(totalFrames) - written)
            let buffer = try #require(
                AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            if let channel = buffer.floatChannelData {
                for index in 0..<count {
                    channel[0][index] = Float(written + index) / Float(rate)
                }
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
            written += count
        }
        return url
    }

    private func mixRead(
        files: [(url: URL, start: Double)], holes: [(start: Double, end: Double)],
        from outputTime: Double, frames: Int
    ) throws -> [Float] {
        let mixer = TrackMixer(files: files, muteHoles: holes)
        return try #require(mixer.read(at: outputTime, frames: frames).first)
    }

    @Test func muteHoleSilencesTheSpanAndShiftsLaterAudioLate() throws {
        let url = try rampFile(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: url) }
        let holes = [(start: 0.25, end: 0.75)]

        // Before the hole: ramp values map linearly.
        var before = try mixRead(files: [(url, 0)], holes: holes, from: 0.0, frames: 2400)
        #expect(abs(before[0] - 0.0) < 0.0005)
        let beforeLast = Float(2400.0 / rate)
        let beforeLastSample = before.removeLast()
        #expect(abs(beforeLastSample - beforeLast) < 0.01)

        // Inside the hole: silence.
        let inside = try mixRead(files: [(url, 0)], holes: holes, from: 0.3, frames: 2400)
        #expect(inside.allSatisfy { $0 == 0 }, "muted span must be silent, not early audio")

        // After the hole: output 0.8s maps to file frame 0.3s.
        let after = try mixRead(files: [(url, 0)], holes: holes, from: 0.8, frames: 1200)
        #expect(abs(after[0] - 0.3) < 0.005, "post-mute audio must not play early")

        // Coverage extends by the hole: output 1.2s maps to file 0.7s.
        let tail = try mixRead(files: [(url, 0)], holes: holes, from: 1.2, frames: 1200)
        #expect(abs(tail[0] - 0.7) < 0.005, "the recording's tail must not be truncated")
    }

    @Test func holeSpanningAChunkKeepsBothSidesAligned() throws {
        let url = try rampFile(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: url) }
        // Read 0.15s–0.35s in one chunk: the hole starts mid-chunk.
        let chunk = try mixRead(files: [(url, 0)], holes: [(0.25, 0.75)], from: 0.15, frames: 9600)
        // First 0.10s carries file frames 7200…12000 (0.15s…0.25s).
        #expect(abs(chunk[0] - 0.15) < 0.005)
        let lastCovered = chunk[4800 - 1]
        let expectedEdge = Float(0.25 - 1.0 / rate)
        #expect(abs(lastCovered - expectedEdge) < 0.005)
        // From the hole onward the chunk is silent.
        #expect(chunk[4800...].allSatisfy { $0 == 0 })
    }

    @Test func noHolesKeepsLinearMapping() throws {
        let url = try rampFile(seconds: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = try mixRead(files: [(url, 0.1)], holes: [], from: 0.1, frames: 2400)
        #expect(abs(chunk[0]) < 0.0005)
        let withStart = try mixRead(files: [(url, 0.5)], holes: [], from: 0.6, frames: 2400)
        #expect(abs(withStart[0] - 0.1) < 0.005)
    }
}
