import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Audio buffer utilities for recording: pause-aware retiming
/// and the best-effort mic level meter.
/// Retimes one audio buffer to an output presentation timestamp,
/// preserving per-sample timing. The service maps every sample
/// through the pause-aware timebase before the writer sees it.
public enum AudioRetimer {
    public static func retime(_ buffer: CMSampleBuffer, to presentationTime: CMTime) -> CMSampleBuffer? {
        let sampleCount = CMSampleBufferGetNumSamples(buffer)
        guard sampleCount > 0 else {
            return nil
        }
        let total = CMSampleBufferGetDuration(buffer)
        guard total.isValid, total.seconds.isFinite else {
            return nil
        }
        // Per-sample entries: explicit and unambiguous for any
        // downstream reader (buffer sizes stay small).
        let sampleDuration = CMTimeMultiplyByFloat64(total, multiplier: 1 / Float64(sampleCount))
        var entries: [CMSampleTimingInfo] = []
        entries.reserveCapacity(sampleCount)
        for index in 0..<sampleCount {
            entries.append(
                CMSampleTimingInfo(
                    duration: sampleDuration,
                    presentationTimeStamp: presentationTime
                        + CMTimeMultiply(
                            sampleDuration, multiplier: Int32(index)),
                    decodeTimeStamp: .invalid))
        }
        var copy: CMSampleBuffer?
        let status: OSStatus = entries.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else {
                return -1
            }
            var out: CMSampleBuffer?
            let result = CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault, sampleBuffer: buffer,
                sampleTimingEntryCount: sampleCount,
                sampleTimingArray: base,
                sampleBufferOut: &out)
            copy = out
            return result
        }
        guard status == noErr else {
            return nil
        }
        return copy
    }
}

/// Best-effort mic level from a delivered buffer (float32 or int16
/// linear PCM). Nil means unmeasurable (the meter idles rather than
/// guessing).
public enum AudioLevelMeter {
    public static func peak(of sampleBuffer: CMSampleBuffer) -> Float? {
        guard
            let format = CMSampleBufferGetFormatDescription(sampleBuffer),
            let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
            basic.mFormatID == kAudioFormatLinearPCM
        else {
            return nil
        }
        var block: CMBlockBuffer?
        let needed = bufferListSize(of: sampleBuffer)
        guard needed > 0 else {
            return nil
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { raw.deallocate() }
        let listPointer = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil,
            bufferListOut: listPointer, bufferListSize: needed,
            blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, blockBufferOut: &block)
        guard status == noErr else {
            return nil
        }
        // First-buffer header: identical prefix layout to
        // AudioBufferList (count + first AudioBuffer).
        struct FirstBuffer {
            var count: UInt32
            var buffer: AudioBuffer
        }
        let header = raw.bindMemory(to: FirstBuffer.self, capacity: 1)
        guard header.pointee.count >= 1, let data = header.pointee.buffer.mData else {
            return nil
        }
        let frames = Int(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0 else {
            return nil
        }
        let isFloat = (basic.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let bits = basic.mBitsPerChannel
        let channels = Int(basic.mChannelsPerFrame)
        if isFloat, bits == 32 {
            return peakFloat32(data: data, frames: frames, channels: channels)
        }
        if !isFloat, bits == 16 {
            return peakInt16(data: data, frames: frames, channels: channels)
        }
        return nil
    }

    /// Two-phase sizing probe: the list call requires an
    /// exactly-sized buffer.
    private static func bufferListSize(of sampleBuffer: CMSampleBuffer) -> Int {
        var needed = 0
        var scratch = AudioBufferList(
            mNumberBuffers: 0,
            mBuffers: AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil))
        _ = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &needed,
            bufferListOut: &scratch, bufferListSize: 0,
            blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, blockBufferOut: nil)
        return needed
    }

    private static func peakFloat32(data: UnsafeMutableRawPointer, frames: Int, channels: Int) -> Float {
        let samples = UnsafeBufferPointer<Float>(
            start: data.assumingMemoryBound(to: Float.self),
            count: frames * channels)
        return AudioSampleMath.peak(Array(samples))
    }

    private static func peakInt16(data: UnsafeMutableRawPointer, frames: Int, channels: Int) -> Float {
        let raw = UnsafeBufferPointer<Int16>(
            start: data.assumingMemoryBound(to: Int16.self),
            count: frames * channels)
        var peak: Float = 0
        for value in raw {
            let scaled = abs(Float(value) / Float(Int16.max))
            if scaled > peak {
                peak = scaled
            }
        }
        return peak
    }
}
