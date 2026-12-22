import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCCore

extension FlattenedExporter {
    final class CameraReader {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        var latest: CGImage?
        var latestTime: Double
        /// One-slot lookahead. AVAssetReader cannot rewind, so the
        /// sample that ends an advance loop must be held for the next
        /// video frame instead of being consumed and discarded.
        var pending: CMSampleBuffer?

        init(reader: AVAssetReader, output: AVAssetReaderTrackOutput) {
            self.reader = reader
            self.output = output
            latest = nil
            latestTime = -1
            pending = nil
        }

        deinit {
            cancel()
        }

        func cancel() {
            if reader.status == .reading {
                reader.cancelReading()
            }
            pending = nil
            latest = nil
        }

        /// Pulls the next sample, serving the held lookahead first.
        func nextSample() -> CMSampleBuffer? {
            if let held = pending {
                pending = nil
                return held
            }
            return output.copyNextSampleBuffer()
        }

        func hold(_ sample: CMSampleBuffer) {
            pending = sample
        }
    }

    /// Resolves per-frame decisions: the latest journaled camera
    /// decision at or before `time` wins (bubble moves, fullscreen
    /// and visibility toggles mid-recording); without one the
    /// static decision stands.
    static func frameDecisions(
        _ decisions: FlattenedDecisions, at time: Double, events: EventJournal
    ) -> FlattenedDecisions {
        guard decisions.camera != nil, let live = events.camera(at: time) else {
            return decisions
        }
        var frame = decisions
        frame.camera = live
        return frame
    }

    static func makeCameraReader(
        bundleURL: URL, manifest: SourceBundleManifest, decisions: FlattenedDecisions
    ) async throws -> CameraReader? {
        guard decisions.camera != nil, manifest.hasCameraTrack else {
            return nil
        }
        let url = bundleURL.appendingPathComponent(SourceBundleLayout.cameraTrack)
        let (reader, output) = try await makeVideoReader(url: url)
        return CameraReader(reader: reader, output: output)
    }

    static func readCameraFrame(camera: CameraReader?, at time: Double) -> CGImage? {
        guard let camera else {
            return nil
        }
        // Advance while the next sample is still at or before the
        // video time; keep the latest (both streams are monotonic).
        // A sample from the future is held for the next video frame:
        // the reader cannot rewind, and dropping it froze the bubble
        // whenever the camera cadence matched the video's.
        while let sample = camera.nextSample() {
            let sampleTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard sampleTime <= time + 0.001 else {
                camera.hold(sample)
                break
            }
            if let pixels = CMSampleBufferGetImageBuffer(sample),
                let image = PixelBufferConvert.toCGImage(pixels)
            {
                camera.latest = image
                camera.latestTime = sampleTime
            }
        }
        return camera.latest
    }
}
