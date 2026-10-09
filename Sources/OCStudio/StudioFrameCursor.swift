import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCRecording

/// Sequential decoded-frame cursor over one video track. Frames
/// advance monotonically; the cursor holds the latest frame at or
/// before the requested time.
final class VideoFrameCursor: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let lock = NSLock()
    private nonisolated(unsafe) var held: CGImage?
    private nonisolated(unsafe) var heldTime: Double = -1
    private nonisolated(unsafe) var nextSample: CMSampleBuffer?
    private nonisolated(unsafe) var nextTime: Double?

    var current: CGImage? {
        lock.withLock { held }
    }

    var currentTime: Double {
        lock.withLock { heldTime }
    }

    init(url: URL) async throws {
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
        output.alwaysCopiesSampleData = false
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

    private func store(sample: CMSampleBuffer?, stamp: Double) {
        let image = sample.flatMap(CMSampleBufferGetImageBuffer).flatMap(PixelBufferConvert.toCGImage)
        lock.withLock {
            if let image {
                held = image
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
