import AVFoundation
import Foundation
import OCCore

/// Flattened-audio mix and mux half of `FlattenedExporter`: chunked
/// (bounded-memory) PCM mix of retained mic/system tracks with
/// mute-span silence and gains, AAC re-encode, and composition mux
/// with the composited video track.
extension FlattenedExporter {
    static func mixAudio(
        inputs: FlattenedInputs,
        origin: Double,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws -> URL? {
        let duration = inputs.manifest.outputDuration
        guard duration > 0 else {
            return nil
        }
        let files = mixInputFiles(inputs: inputs)
        guard !files.mic.isEmpty || !files.system.isEmpty else {
            return nil
        }
        let channels =
            inputs.decisions.monoMix
            ? 1
            : max(
                trackChannels(files.mic.first?.url), trackChannels(files.system.first?.url), 1)
        let mixedURL = inputs.bundleURL.appendingPathComponent("export-mixed.m4a")
        try? FileManager.default.removeItem(at: mixedURL)
        let output = try makeMixOutput(url: mixedURL, channels: channels)
        // Mute spans are holes in the retained mic file (muted speech
        // is never written): the mixer maps output time past them, so
        // the spans play as silence without zeroing unrelated samples.
        let muteHoles = inputs.events.muteSpans()
        let job = AudioMixJob(
            inputs: inputs, mic: TrackMixer(files: files.mic, muteHoles: muteHoles),
            system: TrackMixer(files: files.system),
            output: output, channels: channels, mixedURL: mixedURL)
        // The mix timeline starts at the first video frame's origin so
        // audio content stays sample-aligned with the video export.
        try await job.run(
            from: origin, duration: duration, progress: progress, isCancelled: isCancelled)
        return mixedURL
    }

    /// Resolves retained mic/system segment files onto the output
    /// timeline (empty segment lists mean one segment at zero).
    static func mixInputFiles(inputs: FlattenedInputs) -> (
        mic: [(url: URL, start: Double)], system: [(url: URL, start: Double)]
    ) {
        var micFiles: [(url: URL, start: Double)] = []
        if inputs.manifest.hasMicTrack {
            let segments =
                inputs.manifest.micSegments.isEmpty
                ? [SourceBundleLayout.micTrack(segment: 0)] : inputs.manifest.micSegments
            for (index, name) in segments.enumerated() {
                let start =
                    index < inputs.manifest.micSegmentStarts.count
                    ? inputs.manifest.micSegmentStarts[index] : 0
                micFiles.append((inputs.bundleURL.appendingPathComponent(name), start))
            }
        }
        var systemFiles: [(url: URL, start: Double)] = []
        if inputs.manifest.hasSystemTrack {
            systemFiles.append(
                (
                    inputs.bundleURL.appendingPathComponent(SourceBundleLayout.systemTrack),
                    inputs.manifest.systemStartOutput
                ))
        }
        return (micFiles, systemFiles)
    }

    static func mux(
        videoURL: URL, audioURL: URL, outputURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        guard
            let videoTrack = try? await videoAsset.loadTracks(withMediaType: .video).first,
            let audioTrack = try? await audioAsset.loadTracks(withMediaType: .audio).first,
            let videoRange = try? await videoTrack.load(.timeRange),
            let audioRange = try? await audioTrack.load(.timeRange),
            let compositionVideo = composition.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mux-tracks"])
        }
        do {
            try compositionVideo.insertTimeRange(videoRange, of: videoTrack, at: .zero)
            try compositionAudio.insertTimeRange(audioRange, of: audioTrack, at: .zero)
        } catch {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mux-insert"])
        }
        let preset = await preferredMuxPreset(for: composition)
        do {
            try await runMuxWithPreset(
                preset, composition: composition, outputURL: outputURL,
                progress: progress, isCancelled: isCancelled)
        } catch {
            if preset == AVAssetExportPresetPassthrough, isCancelled?() != true {
                try? FileManager.default.removeItem(at: outputURL)
                try await runMuxWithPreset(
                    AVAssetExportPresetHighestQuality, composition: composition, outputURL: outputURL,
                    progress: progress, isCancelled: isCancelled)
                return
            }
            throw error
        }
    }

    private static func preferredMuxPreset(for composition: AVAsset) async -> String {
        let compatible = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAssetExportSession.determineCompatibility(
                ofExportPreset: AVAssetExportPresetPassthrough,
                with: composition, outputFileType: .mp4
            ) { result in
                continuation.resume(returning: result)
            }
        }
        return compatible ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality
    }

    private static func runMuxWithPreset(
        _ presetName: String,
        composition: AVAsset,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        guard let session = AVAssetExportSession(asset: composition, presetName: presetName) else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mux-session"])
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        try await runMuxExport(session: session, progress: progress, isCancelled: isCancelled)
    }

    private static func runMuxExport(
        session: AVAssetExportSession,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        // Progress/cancel polling starts immediately after `exportAsynchronously`
        // kicks off so `status` is already active and polling cannot return early.
        let boxed = MuxSessionBox(session: session)
        let finished = RecordingCancelFlag()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            boxed.session.exportAsynchronously {
                finished.cancel()
                switch boxed.session.status {
                case .completed:
                    progress?(1)
                    continuation.resume()
                case .cancelled:
                    if let url = boxed.session.outputURL {
                        try? FileManager.default.removeItem(at: url)
                    }
                    continuation.resume(
                        throwing: OCError(code: .recordingCancelled, details: ["stage": "mux"]))
                case .failed, .unknown:
                    if let url = boxed.session.outputURL {
                        try? FileManager.default.removeItem(at: url)
                    }
                    continuation.resume(
                        throwing: OCError(
                            code: .recordingFinalizeFailed,
                            details: [
                                "stage": "mux-export",
                                "underlying": boxed.session.error?.localizedDescription ?? "none",
                            ]))
                case .exporting, .waiting:
                    continuation.resume(
                        throwing: OCError(code: .internalInvariant, details: ["stage": "mux-state"]))
                @unknown default:
                    continuation.resume(
                        throwing: OCError(code: .internalInvariant, details: ["stage": "mux-unknown"]))
                }
            }
            Task {
                while !finished.isCancelled,
                    boxed.session.status == .exporting || boxed.session.status == .waiting
                {
                    progress?(Double(boxed.session.progress))
                    if isCancelled?() == true {
                        boxed.session.cancelExport()
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    // MARK: - Mix I/O

    private static func trackChannels(_ url: URL?) -> Int {
        guard let url, let file = try? AVAudioFile(forReading: url) else {
            return 0
        }
        return Int(file.processingFormat.channelCount)
    }

    private static func makeMixOutput(url: URL, channels: Int) throws -> AVAudioFile {
        do {
            return try AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: AudioSampleMath.mixSampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: 128_000 * channels,
                ],
                commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw OCError(
                code: .recordingFinalizeFailed, details: ["stage": "mix-output"])
        }
    }

    static func writeChunk(
        _ mixed: [[Float]], frames: Int, channels: Int, to output: AVAudioFile
    ) throws {
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
            let channelData = buffer.floatChannelData
        else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-buffer"])
        }
        for channel in 0..<channels {
            let source = channel < mixed.count ? mixed[channel] : []
            for index in 0..<frames {
                channelData[channel][index] = index < source.count ? source[index] : 0
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        do {
            try output.write(from: buffer)
        } catch {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-write"])
        }
    }
}

/// One chunked mix pass. The struct carries the loop inputs so
/// `mixAudio` stays within the body/parameter rules.
private struct AudioMixJob {
    let inputs: FlattenedInputs
    let mic: TrackMixer
    let system: TrackMixer
    let output: AVAudioFile
    let channels: Int
    let mixedURL: URL

    func run(
        from origin: Double,
        duration: Double,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let chunkDuration = 5.0
        var cursor = origin
        while cursor < duration {
            if isCancelled?() == true {
                try? FileManager.default.removeItem(at: mixedURL)
                throw OCError(code: .recordingCancelled, details: ["stage": "audio-mix"])
            }
            let rendered = try renderChunk(at: cursor, duration: duration, chunkDuration: chunkDuration)
            guard rendered else {
                break
            }
            cursor += chunkDuration
            let span = max(duration - origin, 0.001)
            progress?(min((cursor - origin) / span, 1))
        }
    }

    /// Renders one chunk; returns false when no frames remain.
    private func renderChunk(at cursor: Double, duration: Double, chunkDuration: Double) throws -> Bool {
        let frames = Int(
            ((min(cursor + chunkDuration, duration) - cursor) * AudioSampleMath.mixSampleRate)
                .rounded())
        guard frames > 0 else {
            return false
        }
        let micChunk = (try? mic.read(at: cursor, frames: frames)) ?? []
        let systemChunk = (try? system.read(at: cursor, frames: frames)) ?? []
        var mixed = AudioSampleMath.mix(
            mic: micChunk, system: systemChunk,
            micGain: inputs.decisions.micGain, systemGain: inputs.decisions.systemGain)
        if inputs.decisions.monoMix {
            mixed = [AudioSampleMath.toMono(mixed)]
        }
        try FlattenedExporter.writeChunk(mixed, frames: frames, channels: channels, to: output)
        return true
    }
}

/// Sendable box for mux-session polling (see `runMuxExport`).
private final class MuxSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession

    init(session: AVAssetExportSession) {
        self.session = session
    }
}

extension EventJournal {
    /// Mic-mute spans as `(start, end)` output seconds.
    func muteSpans() -> [(start: Double, end: Double)] {
        events.compactMap { event in
            guard event.kind == .micMute, let end = event.muteEnd else {
                return nil
            }
            return (event.outputTime, end)
        }
    }
}
