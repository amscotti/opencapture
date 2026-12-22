import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCRecording

/// Sequential decoded-frame cursor over one video track. Frames
/// advance monotonically; the cursor retains the latest `CVPixelBuffer`
/// at or before the requested time without copying pixels on CPU.
final class VideoFrameCursor: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let lock = NSLock()
    private nonisolated(unsafe) var heldBuffer: CVPixelBuffer?
    private nonisolated(unsafe) var heldImage: CGImage?
    private nonisolated(unsafe) var heldTime: Double = -1
    private nonisolated(unsafe) var nextSample: CMSampleBuffer?
    private nonisolated(unsafe) var nextTime: Double?

    var currentBuffer: CVPixelBuffer? {
        lock.withLock { heldBuffer }
    }

    var current: CGImage? {
        lock.withLock {
            if let heldImage {
                return heldImage
            }
            guard let buffer = heldBuffer, let converted = PixelBufferConvert.toCGImage(buffer) else {
                return nil
            }
            heldImage = converted
            return converted
        }
    }

    var currentTime: Double {
        lock.withLock { heldTime }
    }

    init(url: URL, copyFrames: Bool = false) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "no-video-track"])
        }
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        output.alwaysCopiesSampleData = copyFrames
        guard reader.canAdd(output) else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "reader-track"])
        }
        reader.add(output)
        guard reader.startReading() else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "reader-start"])
        }
    }

    /// Advances to the latest frame at or before `time`.
    func advance(to time: Double) throws {
        while true {
            var sample: CMSampleBuffer? = lock.withLock { nextSample }
            var stamp: Double? = lock.withLock { nextTime }
            if sample == nil {
                guard let pulled = output.copyNextSampleBuffer() else {
                    return
                }
                sample = pulled
                stamp = CMSampleBufferGetPresentationTimeStamp(pulled).seconds
                let captured = stamp
                lock.withLock {
                    nextSample = pulled
                    nextTime = captured
                }
            }
            guard let stamp, stamp <= time else {
                return
            }
            store(sample: sample, stamp: stamp)
        }
    }

    deinit {
        cancel()
    }

    func cancel() {
        lock.withLock {
            if reader.status == .reading {
                reader.cancelReading()
            }
            heldBuffer = nil
            heldImage = nil
            nextSample = nil
            nextTime = nil
        }
    }

    private func store(sample: CMSampleBuffer?, stamp: Double) {
        let buffer = sample.flatMap(CMSampleBufferGetImageBuffer)
        lock.withLock {
            if let buffer {
                heldBuffer = buffer
                heldImage = nil
                heldTime = stamp
            }
            nextSample = nil
            nextTime = nil
        }
    }
}

/// Bounded ring of recently decoded frames for temporal blur reuse.
struct FrameRing: Sendable {
    var capacity: Int
    private var entries: [(time: Double, image: CGImage)] = []

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    mutating func insert(time: Double, image: CGImage) {
        entries.removeAll { $0.time == time }
        entries.append((time: time, image: image))
        entries.sort { $0.time < $1.time }
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    /// Latest frame at or before `time`, or nil when the ring holds
    /// nothing usable (the caller falls back to the live frame).
    func nearest(atOrBefore time: Double) -> CGImage? {
        entries.last { $0.time <= time + 0.000_001 }?.image
    }
}

/// Bounded ring of `CVPixelBuffer` frames for zero-copy GPU temporal blur.
struct BufferRing: @unchecked Sendable {
    var capacity: Int
    private var entries: [(time: Double, buffer: CVPixelBuffer)] = []

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    mutating func insert(time: Double, buffer: CVPixelBuffer) {
        entries.removeAll { $0.time == time }
        entries.append((time: time, buffer: buffer))
        entries.sort { $0.time < $1.time }
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    func nearest(atOrBefore time: Double) -> CVPixelBuffer? {
        entries.last { $0.time <= time + 0.000_001 }?.buffer
    }
}
