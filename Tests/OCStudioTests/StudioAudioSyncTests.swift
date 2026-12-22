import AVFoundation
import CoreMedia
import Foundation
import OCCore
import OCExport
import OCRecording
import TestSupport
import Testing

@testable import OCStudio

@Suite struct StudioAudioSyncTests {
    private func writeAudioSyncFixture(sources: URL) async throws {
        let writer = MP4FileWriter()
        let screenURL = sources.appendingPathComponent("screen.mp4")
        try writer.start(url: screenURL, width: 64, height: 64, frameRate: .fps30, codec: .h264)
        if let pixels = PixelBufferConvert.solid(width: 64, height: 64, red: 50, green: 50, blue: 50) {
            for index in 0..<30 {
                _ = writer.append(pixels, at: CMTime(value: Int64(index * 20), timescale: 600))
            }
        }
        _ = try await writer.finish()

        let micURL = sources.appendingPathComponent("mic-0.m4a")
        let audioWriter = AudioTrackWriter()
        try audioWriter.start(url: micURL, sampleRate: 48_000, channels: 2)
        for sampleIndex in 0..<38 {
            let timestamp = CMTime(value: CMTimeValue(sampleIndex * 1024), timescale: 48_000)
            if let buffer = makePCMSample(frames: 1024, timestamp: timestamp, value: 0.4) {
                _ = audioWriter.append(buffer)
            }
        }
        try await audioWriter.finish()

        let journalDoc = EventJournalDocument(events: [
            JournalEvent(kind: .micMute, outputTime: 0.7, muteEnd: 1.2)
        ])
        try JSONEncoder().encode(journalDoc).write(to: sources.appendingPathComponent("events.json"))
    }

    private func makePCMFormat(channels: Int) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format)
        return status == noErr ? format : nil
    }

    private func makePCMSample(frames: Int, timestamp: CMTime, value: Float) -> CMSampleBuffer? {
        let channels = 2
        guard let format = makePCMFormat(channels: channels) else {
            return nil
        }
        let byteCount = frames * channels * 4
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block) == noErr,
            let block
        else {
            return nil
        }
        var samples = Array(repeating: value, count: frames * channels)
        let copied = samples.withUnsafeMutableBytes { bytes -> Bool in
            bytes.baseAddress.map {
                CMBlockBufferReplaceDataBytes(
                    with: $0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
                    == kCMBlockBufferNoErr
            } ?? false
        }
        guard copied else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: timestamp, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var sampleSize = [channels * 4]
        let created = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: frames, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize, sampleBufferOut: &sample)
        return created == noErr ? sample : nil
    }

    @Test func audioMixOffsetsByScreenStartOutputAndSkipsMicMuteHoles() async throws {
        try await EncoderGate.run {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-audio-sync-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let package = root.appendingPathComponent("sync.ocproj", isDirectory: true)
            let sources = package.appendingPathComponent("sources", isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try await writeAudioSyncFixture(sources: sources)

            let source = StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(
                    screen: "screen.mp4", mic: ["mic-0.m4a"], micStarts: [0.3], journal: "events.json"),
                width: 64, height: 64, duration: 1.2, frameRate: 30, screenStartOutput: 0.2)
            let doc = StudioProjectDocument(
                source: source, segments: [StudioSegment(sourceStart: 0, sourceEnd: 1.2)])
            _ = try StudioStore.save(document: doc, packageURL: package, appVersion: "0.1.0")
            let revision = try StudioExportRevision.capture(document: doc, packageURL: package)
            let plan = AudioMixPlan.build(revision: revision)
            #expect(plan.inputs.count == 1)
            #expect(abs((plan.inputs[0].ranges.first?.timelineStart ?? -1) - 0.1) < 0.01)

            let mixedMuteChunk = try await AudioMixer.mixChunk(plan: plan, start: 0.55, frames: 4800)
            let maxInMute = mixedMuteChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 1
            #expect(maxInMute < 0.001)
            let mixedPostChunk = try await AudioMixer.mixChunk(plan: plan, start: 1.05, frames: 4800)
            let maxPostMute = mixedPostChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 0
            #expect(maxPostMute > 0.1)
        }
    }

    @Test func speedModeTimePitchAndMuteFallbackAndMicMuteRemap() async throws {
        try await EncoderGate.run {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("studio-audio-speed-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let package = root.appendingPathComponent("speed.ocproj", isDirectory: true)
            let sources = package.appendingPathComponent("sources", isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try await writeAudioSyncFixture(sources: sources)

            let source = StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(
                    screen: "screen.mp4", mic: ["mic-0.m4a"], micStarts: [0.3], journal: "events.json"),
                width: 64, height: 64, duration: 1.2, frameRate: 30, screenStartOutput: 0.2)

            // 2x timePitch: timeline duration halves (0.6s), mic starts at timeline 0.05s,
            // mute span [0.7, 1.2] in output time maps to source [0.5, 1.0] -> timeline [0.25, 0.5].
            let fastDoc = StudioProjectDocument(
                source: source,
                segments: [StudioSegment(sourceStart: 0, sourceEnd: 1.2, rate: 2.0)],
                audio: StudioAudioMix(speedMode: .timePitch))
            _ = try StudioStore.save(document: fastDoc, packageURL: package, appVersion: "0.1.0")
            let fastRev = try StudioExportRevision.capture(document: fastDoc, packageURL: package)
            let fastPlan = AudioMixPlan.build(revision: fastRev)
            #expect(abs(fastPlan.timelineDuration - 0.6) < 0.001)
            #expect(abs((fastPlan.inputs[0].ranges.first?.timelineStart ?? -1) - 0.05) < 0.01)
            #expect(abs((fastPlan.inputs[0].ranges.first?.rate ?? -1) - 2.0) < 0.001)

            // Before mute hole (timeline 0.05..0.24) should contain audible stretched signal.
            let audibleChunk = try await AudioMixer.mixChunk(plan: fastPlan, start: 0.08, frames: 4800)
            let maxAudible = audibleChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 0
            #expect(maxAudible > 0.05)
            // Inside remapped mute hole (timeline 0.30..0.40) should stay silent.
            let mutedChunk = try await AudioMixer.mixChunk(plan: fastPlan, start: 0.30, frames: 4800)
            let maxMuted = mutedChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 1
            #expect(maxMuted < 0.001)

            // Explicit speedMode == .mute produces exact-length silence.
            var muteModeDoc = fastDoc
            muteModeDoc.audio.speedMode = .mute
            let mutePlan = AudioMixPlan.build(
                revision: try StudioExportRevision.capture(document: muteModeDoc, packageURL: package))
            let muteModeChunk = try await AudioMixer.mixChunk(plan: mutePlan, start: 0.08, frames: 4800)
            let maxMuteMode = muteModeChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 1
            #expect(maxMuteMode < 0.000_1)

            // Out-of-range rate (8x > 4x) falls back to exact-length silence even in .timePitch mode.
            let ultraFastDoc = StudioProjectDocument(
                source: source,
                segments: [StudioSegment(sourceStart: 0, sourceEnd: 1.2, rate: 8.0)],
                audio: StudioAudioMix(speedMode: .timePitch))
            let ultraPlan = AudioMixPlan.build(
                revision: try StudioExportRevision.capture(document: ultraFastDoc, packageURL: package))
            #expect(abs(ultraPlan.timelineDuration - 0.15) < 0.001)
            let ultraChunk = try await AudioMixer.mixChunk(plan: ultraPlan, start: 0.0, frames: 4800)
            let maxUltra = ultraChunk.map { max(abs($0.0), abs($0.1)) }.max() ?? 1
            #expect(maxUltra < 0.000_1)
        }
    }
}
