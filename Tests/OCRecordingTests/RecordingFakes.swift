import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import OCCore
@testable import OCRecording

/// Scripted fake sources plus synthetic media builders for
/// headless end-to-end recording tests: the service cannot tell
/// these from live adapters, so stop/finalize/export paths run for
/// real (actual H.264/AAC encodes, real container writes).
enum RecordingFakes {
    final class Screen: ScreenSource, @unchecked Sendable {
        let frames: AsyncStream<VideoFrame>
        private var continuation: AsyncStream<VideoFrame>.Continuation?
        private let width: Int
        private let height: Int
        private let stopLock = NSLock()
        private var stops = 0

        var stopCount: Int { stopLock.withLock { stops } }

        init(width: Int = 320, height: Int = 240) {
            self.width = width
            self.height = height
            var box: AsyncStream<VideoFrame>.Continuation?
            frames = AsyncStream { box = $0 }
            continuation = box
        }

        func start() async throws {}

        func stop() async {
            stopLock.withLock { stops += 1 }
            continuation?.finish()
        }

        /// Emits `count` frames at host-time `firstHost + i * step`.
        func emit(count: Int, firstHost: Double, step: Double, idle: Bool = false) {
            for index in 0..<count {
                guard
                    let pixels = PixelBufferConvert.solid(
                        width: width, height: height,
                        red: UInt8((index * 40) % 256), green: 120, blue: 200)
                else {
                    continue
                }
                continuation?.yield(
                    VideoFrame(
                        pixelBuffer: pixels,
                        hostTime: firstHost + Double(index) * step,
                        isIdle: idle))
            }
        }
    }

    final class Camera: CameraSource, @unchecked Sendable {
        let frames: AsyncStream<VideoFrame>
        private var continuation: AsyncStream<VideoFrame>.Continuation?

        init() {
            var box: AsyncStream<VideoFrame>.Continuation?
            frames = AsyncStream { box = $0 }
            continuation = box
        }

        func start() async throws {}

        func stop() async {
            continuation?.finish()
        }

        func emit(count: Int, firstHost: Double, step: Double) {
            for index in 0..<count {
                guard
                    let pixels = PixelBufferConvert.solid(
                        width: 160, height: 120, red: 200, green: UInt8((index * 60) % 256), blue: 90)
                else {
                    continue
                }
                continuation?.yield(
                    VideoFrame(pixelBuffer: pixels, hostTime: firstHost + Double(index) * step))
            }
        }
    }

    final class Audio: AudioSource, @unchecked Sendable {
        let frames: AsyncStream<AudioFrame>
        let formatChanges: AsyncStream<AudioFormatChange>
        private var continuation: AsyncStream<AudioFrame>.Continuation?

        init() {
            var box: AsyncStream<AudioFrame>.Continuation?
            frames = AsyncStream { box = $0 }
            continuation = box
            formatChanges = AsyncStream { $0.finish() }
        }

        func start() async throws {}

        func stop() async {
            continuation?.finish()
        }

        /// Emits `count` PCM buffers (1024 frames each) at 48 kHz
        /// stereo starting at `firstHost`.
        func emit(count: Int, firstHost: Double, value: Float = 0.5) {
            for index in 0..<count {
                let pts = CMTime(
                    seconds: firstHost + Double(index) * 1024 / 48_000, preferredTimescale: 48_000)
                guard
                    let buffer = TestAudioBuffers.pcm(
                        frames: 1024, rate: 48_000, channels: 2, pts: pts, value: value)
                else {
                    continue
                }
                continuation?.yield(
                    AudioFrame(
                        sampleBuffer: buffer,
                        hostTime: firstHost + Double(index) * 1024 / 48_000,
                        sampleRate: 48_000, channels: 2))
            }
        }
    }

    final class Events: InputEventSource, @unchecked Sendable {
        let events: AsyncStream<ObservedInputEvent>
        private var continuation: AsyncStream<ObservedInputEvent>.Continuation?

        init() {
            var box: AsyncStream<ObservedInputEvent>.Continuation?
            events = AsyncStream { box = $0 }
            continuation = box
        }

        func start() async throws {}

        func stop() async {
            continuation?.finish()
        }

        func emit(_ event: ObservedInputEvent) {
            continuation?.yield(event)
        }
    }
}

/// Synthetic linear-PCM sample buffers for audio-path tests.
enum TestAudioBuffers {
    /// Float32 PCM format description for `rate`/`channels`.
    static func pcmFormat(rate: Double, channels: Int) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault, asbd: &asbd,
                layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                extensions: nil, formatDescriptionOut: &format) == noErr,
            let format
        else {
            return nil
        }
        return format
    }

    /// One float32 PCM buffer: `frames` samples at `rate`/`channels`
    /// filled with `value`, stamped at `pts`.
    static func pcm(
        frames: Int, rate: Double, channels: Int, pts: CMTime, value: Float
    ) -> CMSampleBuffer? {
        guard let format = pcmFormat(rate: rate, channels: channels) else {
            return nil
        }
        let byteCount = frames * channels * 4
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil,
                blockLength: byteCount, blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil, offsetToData: 0, dataLength: byteCount,
                flags: 0, blockBufferOut: &block) == noErr,
            let block
        else {
            return nil
        }
        var samples = Array(repeating: value, count: frames * channels)
        let copied = samples.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else {
                return false
            }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: block,
                offsetIntoDestination: 0, dataLength: byteCount) == kCMBlockBufferNoErr
        }
        guard copied else {
            return nil
        }
        // A single timing entry describes PER-SAMPLE timing: total
        // duration is entry.duration × sampleCount.
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
            presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var sampleSize = [channels * 4]
        guard
            CMSampleBufferCreate(
                allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
                makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                sampleCount: frames, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr
        else {
            return nil
        }
        return sample
    }
}
