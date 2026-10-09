import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Flattened export from a source bundle (post-stop default): reads
/// the cursor-free screen track, composites the decisions (cursor,
/// clicks, keys, camera), mixes retained audio with mute-span
/// silence, and muxes to one MP4 — or renders a sampled GIF. The same
/// decisions object drives preview and export, so re-running export
/// with changed decisions (DoD 2's recomposition proof) never needs
/// a new recording.
/// Shared bundle inputs for the flattened video/audio passes.
struct FlattenedInputs: Sendable {
    var bundleURL: URL
    var manifest: SourceBundleManifest
    var events: EventJournal
    var decisions: FlattenedDecisions
}

public enum FlattenedExporter {
    /// Exports one flattened MP4. Progress runs 0–1; cancel releases
    /// the partial file and throws `recordingCancelled`.
    public static func export(
        bundleURL: URL,
        decisions: FlattenedDecisions,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let manifest = try SourceBundleReader.loadManifest(bundleURL: bundleURL)
        let journal = try SourceBundleReader.loadJournal(bundleURL: bundleURL)
        let events = EventJournal(document: journal)
        let inputs = FlattenedInputs(
            bundleURL: bundleURL, manifest: manifest, events: events, decisions: decisions)
        let videoTemp = bundleURL.appendingPathComponent("export-video.mp4")
        try? FileManager.default.removeItem(at: videoTemp)
        do {
            try await renderVideo(
                inputs: inputs, outputURL: videoTemp,
                progress: { value in progress?(value * 0.8) }, isCancelled: isCancelled)
            // The screen track's absolute output start is the export
            // origin: the mix timeline begins there so audio lands at
            // its true offset from the first video frame instead of
            // drifting late by the capture-start latency.
            let mixed = try await mixAudio(
                inputs: inputs, origin: inputs.manifest.screenStartOutput,
                progress: { value in progress?(0.8 + value * 0.1) }, isCancelled: isCancelled)
            if let mixed {
                try await mux(
                    videoURL: videoTemp, audioURL: mixed, outputURL: outputURL,
                    progress: { value in progress?(0.9 + value * 0.1) }, isCancelled: isCancelled)
                try? FileManager.default.removeItem(at: mixed)
            } else {
                try await RecordingFinalizer.commitFile(staged: videoTemp, destination: outputURL)
            }
            try? FileManager.default.removeItem(at: videoTemp)
        } catch {
            try? FileManager.default.removeItem(at: videoTemp)
            throw error
        }
    }

    /// Exports one flattened GIF from the bundle (import/re-encode
    /// path and bundle GIF rendering). Frames sample per the quality
    /// map with preserved presentation timing.
    public static func exportGIF(
        bundleURL: URL,
        decisions: FlattenedDecisions,
        slider: Double,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let manifest = try SourceBundleReader.loadManifest(bundleURL: bundleURL)
        let journal = try SourceBundleReader.loadJournal(bundleURL: bundleURL)
        let events = EventJournal(document: journal)
        let map = GIFQualityMap.map(slider)
        let screenURL = bundleURL.appendingPathComponent(SourceBundleLayout.screenTrack)
        let (screenReader, screenOutput) = try await makeVideoReader(url: screenURL)
        let camera = try await makeCameraReader(
            bundleURL: bundleURL, manifest: manifest, decisions: decisions)
        guard screenReader.startReading() else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "gif-reader"])
        }
        _ = camera?.reader.startReading()
        let session = try GIFEncodeSession(url: outputURL, loopCount: 0)
        do {
            var index = 0
            var lastOutput = 0.0
            let duration = max(manifest.outputDuration, 0.001)
            while let sample = screenOutput.copyNextSampleBuffer() {
                if isCancelled?() == true {
                    throw OCError(code: .recordingCancelled, details: ["stage": "gif-export"])
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                index += 1
                guard index % map.frameInterval == 0 else {
                    continue
                }
                let cameraFrame = readCameraFrame(camera: camera, at: time)
                guard
                    let pixels = CMSampleBufferGetImageBuffer(sample),
                    let screen = PixelBufferConvert.toCGImage(pixels),
                    let composed = RecordingCompositor.composite(
                        screen: screen, moment: FrameMoment(journal: events, time: time + manifest.screenStartOutput),
                        cameraFrame: cameraFrame,
                        decisions: frameDecisions(decisions, at: time + manifest.screenStartOutput, events: events),
                        outputSize: CGSize(width: manifest.outputWidth, height: manifest.outputHeight))
                else {
                    continue
                }
                let sized = GIFEncoder.scaled(composed, scale: map.scale) ?? composed
                try session.append(sized, delay: max(time - lastOutput, 0.02))
                lastOutput = time
                progress?(min(time / duration, 1))
            }
            try session.finish()
        } catch {
            session.cancel()
            throw error
        }
    }

    // MARK: - Video

    private static func renderVideo(
        inputs: FlattenedInputs,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let screenURL = inputs.bundleURL.appendingPathComponent(SourceBundleLayout.screenTrack)
        let (reader, output) = try await makeVideoReader(url: screenURL)
        let camera = try await makeCameraReader(
            bundleURL: inputs.bundleURL, manifest: inputs.manifest, decisions: inputs.decisions)
        guard reader.startReading() else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "video-reader"])
        }
        _ = camera?.reader.startReading()
        let writer = MP4FileWriter()
        try writer.start(
            url: outputURL, width: inputs.manifest.outputWidth, height: inputs.manifest.outputHeight,
            frameRate: inputs.manifest.frameRate, codec: inputs.manifest.codec)
        let duration = max(inputs.manifest.outputDuration, 0.001)
        do {
            while let sample = output.copyNextSampleBuffer() {
                if isCancelled?() == true {
                    writer.cancel()
                    throw OCError(code: .recordingCancelled, details: ["stage": "video-export"])
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                let cameraFrame = readCameraFrame(camera: camera, at: time)
                guard
                    let pixels = CMSampleBufferGetImageBuffer(sample),
                    let screen = PixelBufferConvert.toCGImage(pixels),
                    let composed = RecordingCompositor.composite(
                        screen: screen,
                        moment: FrameMoment(journal: inputs.events, time: time + inputs.manifest.screenStartOutput),
                        cameraFrame: cameraFrame,
                        decisions: frameDecisions(
                            inputs.decisions, at: time + inputs.manifest.screenStartOutput, events: inputs.events),
                        outputSize: CGSize(
                            width: inputs.manifest.outputWidth, height: inputs.manifest.outputHeight)),
                    let out = PixelBufferConvert.toPixelBuffer(composed)
                else {
                    continue
                }
                try await appendWaiting(frame: out, at: time, writer: writer)
                progress?(min(time / duration, 1))
            }
            _ = try await writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
    }

    /// Appends one frame, waiting out encoder backpressure (fails
    /// after ~3s so a wedged writer cannot hang export forever).
    private static func appendWaiting(
        frame: CVPixelBuffer, at time: Double, writer: MP4FileWriter
    ) async throws {
        var attempts = 0
        while !writer.append(frame, at: CMTime(seconds: time, preferredTimescale: 600)) {
            if writer.hasFailed {
                throw OCError(code: .recordingFinalizeFailed, details: ["stage": "video-append"])
            }
            attempts += 1
            if attempts > 600 {
                throw OCError(code: .recordingFinalizeFailed, details: ["stage": "video-backpressure"])
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func makeVideoReader(url: URL) async throws -> (
        reader: AVAssetReader, output: AVAssetReaderTrackOutput
    ) {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        guard let track = tracks.first else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "reader-track"])
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "reader-add"])
        }
        reader.add(output)
        return (reader, output)
    }

    private final class CameraReader {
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
    private static func frameDecisions(
        _ decisions: FlattenedDecisions, at time: Double, events: EventJournal
    ) -> FlattenedDecisions {
        guard decisions.camera != nil, let live = events.camera(at: time) else {
            return decisions
        }
        var frame = decisions
        frame.camera = live
        return frame
    }

    private static func makeCameraReader(
        bundleURL: URL, manifest: SourceBundleManifest, decisions: FlattenedDecisions
    ) async throws -> CameraReader? {
        guard decisions.camera != nil, manifest.hasCameraTrack else {
            return nil
        }
        let url = bundleURL.appendingPathComponent(SourceBundleLayout.cameraTrack)
        let (reader, output) = try await makeVideoReader(url: url)
        return CameraReader(reader: reader, output: output)
    }

    private static func readCameraFrame(camera: CameraReader?, at time: Double) -> CGImage? {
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
