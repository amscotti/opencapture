import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import Testing

@testable import OCRecording

@Suite struct LiveScreenRecorderTests {
    private static func makeSampleBuffer(status: SCFrameStatus?) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: 1, timescale: 30),
            decodeTimeStamp: .invalid)
        var buffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: nil,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &buffer)
        #expect(createStatus == noErr)
        let sampleBuffer = try #require(buffer)
        if let status {
            let attachments = try #require(
                CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true))
            let dictionary = unsafeBitCast(
                CFArrayGetValueAtIndex(attachments, 0),
                to: CFMutableDictionary.self)
            let key = Unmanaged.passUnretained(SCStreamFrameInfo.status.rawValue as CFString).toOpaque()
            let value = Unmanaged.passUnretained(status.rawValue as CFNumber).toOpaque()
            CFDictionarySetValue(dictionary, key, value)
        }
        return sampleBuffer
    }

    @Test func readsFrameStatusFromSampleAttachments() throws {
        let complete = try Self.makeSampleBuffer(status: .complete)
        let idle = try Self.makeSampleBuffer(status: .idle)
        let missing = try Self.makeSampleBuffer(status: nil)

        #expect(LiveScreenRecorder.frameStatus(complete) == .complete)
        #expect(LiveScreenRecorder.frameStatus(idle) == .idle)
        #expect(LiveScreenRecorder.frameStatus(missing) == nil)
    }

    private static func makePixelBuffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, 16, 16, kCVPixelFormatType_32BGRA, nil, &buffer)
        #expect(status == kCVReturnSuccess)
        return try #require(buffer)
    }

    @Test func finalHeldFrameAdvancesQuietStreamToStopTime() throws {
        let pixels = try Self.makePixelBuffer()
        let held = try #require(
            LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: pixels, lastHostTime: 1.978, stopTime: 5.0))
        #expect(held.hostTime == 5.0)
        #expect(held.isIdle)
        #expect(held.pixelBuffer === pixels)
    }

    @Test func finalHeldFrameSkipsMissingOrTooCloseFrames() throws {
        let pixels = try Self.makePixelBuffer()
        #expect(LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: nil, lastHostTime: 1.0, stopTime: 5.0) == nil)
        #expect(LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: pixels, lastHostTime: 0, stopTime: 5.0) == nil)
        #expect(LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: pixels, lastHostTime: 5.0, stopTime: 5.001) == nil)
        #expect(LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: pixels, lastHostTime: 5.0, stopTime: 4.9) == nil)
        #expect(LiveScreenRecorder.finalHeldFrame(lastPixelBuffer: pixels, lastHostTime: 1.0, stopTime: .nan) == nil)
    }
}
