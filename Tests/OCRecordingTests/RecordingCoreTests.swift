import Foundation
import Testing

@testable import OCCore
@testable import OCRecording

@Suite struct RecordingStateMachineTests {
    @Test func happyPathToFinish() throws {
        var machine = RecordingStateMachine()
        #expect(machine.phase == .idle)
        try machine.beginCountdown(seconds: 2)
        #expect(machine.isLive)
        #expect(try machine.tickCountdown() == 1)
        #expect(try machine.tickCountdown() == nil)
        try machine.beginRecording()
        #expect(machine.isRecording)
        try machine.pause()
        try machine.resume()
        #expect(machine.pauseCount == 1)
        try machine.beginFinalizing()
        #expect(!machine.isLive)
        try machine.finish()
        #expect(machine.phase == .idle)
    }

    @Test func zeroCountdownSkipsToRecording() throws {
        var machine = RecordingStateMachine()
        try machine.beginCountdown(seconds: 0)
        #expect(try machine.tickCountdown() == nil)
        try machine.beginRecording()
        #expect(machine.isRecording)
    }

    @Test func discardReturnsToIdleFromLivePhases() throws {
        for phase in [RecordingPhase.countdown(remainingSeconds: 3), .recording, .paused] {
            var machine = RecordingStateMachine(phase: phase)
            try machine.discard()
            #expect(machine.phase == .idle)
        }
    }

    @Test func invalidTransitionsThrow() {
        var idle = RecordingStateMachine()
        #expect(throws: OCError.self) { try idle.pause() }
        #expect(throws: OCError.self) { try idle.resume() }
        #expect(throws: OCError.self) { try idle.beginFinalizing() }
        #expect(throws: OCError.self) { try idle.finish() }
        #expect(throws: OCError.self) { try idle.discard() }

        var recording = RecordingStateMachine(phase: .recording)
        #expect(throws: OCError.self) { try recording.beginCountdown(seconds: 1) }
        #expect(throws: OCError.self) { try recording.beginRecording() }
        #expect(throws: OCError.self) { try recording.resume() }
        #expect(throws: OCError.self) { try recording.finish() }

        var finalizing = RecordingStateMachine(phase: .finalizing)
        #expect(throws: OCError.self) { try finalizing.pause() }
        #expect(throws: OCError.self) { try finalizing.resume() }
        #expect(throws: OCError.self) { try finalizing.discard() }
        #expect(throws: OCError.self) { try finalizing.beginFinalizing() }
    }

    @Test func repeatedPauseResumeCounts() throws {
        var machine = RecordingStateMachine(phase: .recording)
        for _ in 0..<5 {
            try machine.pause()
            try machine.resume()
        }
        #expect(machine.pauseCount == 5)
    }
}

@Suite struct RecordingTimebaseTests {
    @Test func unpausedMappingIsOffsetFromStart() {
        let base = RecordingTimebase(startHostTime: 100)
        #expect(base.outputTime(for: 100) == 0)
        #expect(base.outputTime(for: 103.5) == 3.5)
        #expect(!base.isPausedSample(hostTime: 101))
    }

    @Test func singlePauseRemovesPausedTime() {
        var base = RecordingTimebase(startHostTime: 100)
        base.notePause(at: 105)
        base.noteResume(at: 107)
        #expect(base.outputTime(for: 104) == 4)
        #expect(base.outputTime(for: 108) == 6)
        #expect(base.isPausedSample(hostTime: 106))
        #expect(!base.isPausedSample(hostTime: 107))
        #expect(!base.isPausedSample(hostTime: 104.999))
    }

    @Test func repeatedPausesCompose() {
        var base = RecordingTimebase(startHostTime: 0)
        base.notePause(at: 10)
        base.noteResume(at: 12)
        base.notePause(at: 20)
        base.noteResume(at: 25)
        // 10 + (20-12) + (30-25) = 10 + 8 + 5 = 23.
        #expect(abs(base.outputTime(for: 30) - 23) < 0.0001)
        #expect(base.isPausedSample(hostTime: 11))
        #expect(base.isPausedSample(hostTime: 22))
        #expect(!base.isPausedSample(hostTime: 15))
    }

    @Test func openPauseCountsToQueryTime() {
        var base = RecordingTimebase(startHostTime: 0)
        base.notePause(at: 5)
        #expect(base.isPaused)
        #expect(abs(base.pausedDuration(before: 8) - 3) < 0.0001)
        #expect(abs(base.outputTime(for: 8) - 5) < 0.0001)
        #expect(base.isPausedSample(hostTime: 6))
    }

    @Test func doublePauseAndStrayResumeAreIgnored() {
        var base = RecordingTimebase(startHostTime: 0)
        base.noteResume(at: 3)
        #expect(base.pauses.isEmpty)
        base.notePause(at: 5)
        base.notePause(at: 6)
        base.noteResume(at: 8)
        #expect(base.pauses.count == 1)
        #expect(abs(base.pauses[0].duration - 3) < 0.0001)
    }
}

@Suite struct AVOffsetAnalyzerTests {
    @Test func alignedFixturesPassBothBudgets() {
        // Video flashes lead tones by a stable 12ms over 10 minutes.
        let video = stride(from: 0.0, to: 600.0, by: 30.0).map { $0 }
        let audio = video.map { $0 - 0.012 }
        let verdict = AVOffsetAnalyzer.analyze(videoTimes: video, audioTimes: audio)
        #expect(verdict != nil)
        #expect(abs((verdict?.offsetMs ?? 0) - 12) < 0.5)
        #expect(verdict?.driftMs ?? 99 < 1)
        #expect(verdict?.meetsOffsetBudget == true)
        #expect(verdict?.meetsDriftBudget == true)
    }

    @Test func driftedFixturesFailDriftBudget() {
        var video: [Double] = []
        var audio: [Double] = []
        for index in 0..<20 {
            let time = Double(index) * 30
            video.append(time)
            // Skew grows 2ms per sample: 38ms end-to-end.
            audio.append(time - 0.002 * Double(index))
        }
        let verdict = AVOffsetAnalyzer.analyze(videoTimes: video, audioTimes: audio)
        #expect(verdict?.meetsDriftBudget == false)
    }

    @Test func sparseFixturesAreUnmeasurable() {
        #expect(AVOffsetAnalyzer.analyze(videoTimes: [1], audioTimes: [1]) == nil)
        #expect(AVOffsetAnalyzer.analyze(videoTimes: [1, 2], audioTimes: []) == nil)
    }
}

@Suite struct AudioSampleMathTests {
    @Test func mixAppliesGainsAndPadsShorterTrack() {
        let mic: [[Float]] = [[1, 1, 1, 1]]
        let system: [[Float]] = [[0.5, 0.5]]
        let mixed = AudioSampleMath.mix(mic: mic, system: system, micGain: 0.5, systemGain: 2)
        #expect(mixed.count == 1)
        #expect(mixed[0].count == 4)
        #expect(abs(mixed[0][0] - 1.5) < 0.0001)
        #expect(abs(mixed[0][3] - 0.5) < 0.0001)
    }

    @Test func mixUpmixesMonoToStereoWidth() {
        let mic: [[Float]] = [[1, 2]]
        let system: [[Float]] = [[0.5, 0.5], [0.25, 0.25]]
        let mixed = AudioSampleMath.mix(mic: mic, system: system, micGain: 1, systemGain: 1)
        #expect(mixed.count == 2)
        #expect(abs(mixed[0][0] - 1.5) < 0.0001)
        #expect(abs(mixed[1][1] - 2.25) < 0.0001)
    }

    @Test func muteSpansZeroExactlyTheirRange() {
        let samples: [[Float]] = [Array(repeating: 1, count: 100)]
        let muted = AudioSampleMath.applyMuteSpans(
            samples, sampleRate: 10, spans: [(start: 2, end: 5)])
        #expect(muted[0][19] == 1)
        #expect(muted[0][20] == 0)
        #expect(muted[0][49] == 0)
        #expect(muted[0][50] == 1)
    }

    @Test func toMonoAveragesChannels() {
        let mono = AudioSampleMath.toMono([[2, 4], [0, 2]])
        #expect(mono == [1, 3])
    }

    @Test func resampleRoundTripPreservesLength() {
        let source = (0..<480).map { Float($0) / 480 }
        let down = AudioSampleMath.resample(source, fromRate: 48_000, toRate: 24_000)
        #expect(down.count == 240)
        let resampled = AudioSampleMath.resample(down, fromRate: 24_000, toRate: 48_000)
        #expect(resampled.count == 480)
    }

    @Test func peakFindsAbsoluteMaximum() {
        #expect(AudioSampleMath.peak([0.1, -0.7, 0.3]) == 0.7)
        #expect(AudioSampleMath.peak([]) == 0)
    }
}
