import CoreMedia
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
}
