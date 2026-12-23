import AppKit
import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCDesign
import OCExport
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCUIOverlay
import OCUIRecording

/// Recording delivery for the live session: naming, poster,
/// prepare/save, QAO presentation, history recording, and
/// output cleanup on discard.
extension SessionController {
    private struct PersistedRecording {
        let prepared: PreparedImage
        let savedURL: URL?
        let error: OCError?
    }

    // MARK: - Delivery

    func deliverRecording(_ finished: FinishedRecording, selection: RecordingSetupSelection) async {
        let snapshot = await settings.current()
        let fileExtension = finished.flavor == .gif ? "gif" : "mp4"
        guard
            let filename = await resolveMovieFilename(
                snapshot: snapshot, fileExtension: fileExtension)
        else {
            // Discard at naming: nothing reaches history or QAO, and
            // the staged outputs are removed.
            await discardRecordingOutputs(finished)
            await teardownRecording()
            return
        }
        guard let poster = await moviePoster(url: finished.flattenedStagedURL) else {
            await discardRecordingOutputs(finished)
            abortRecording(with: OCError(code: .outputFailed, recovery: .retry))
            return
        }
        let plan = RecordingOutputPlan.plan(rules: snapshot.afterCapture)
        let persisted = await persistRecordingMovie(
            finished: finished, filename: filename,
            poster: poster.encoded, snapshot: snapshot, plan: plan)
        if plan.copyFile {
            let fileURL = persisted.savedURL ?? persisted.prepared.staged?.fileURL ?? finished.flattenedStagedURL
            if !clipboard.copyFile(url: fileURL) {
                OCLog.capture.error("recording copy-file failed")
            }
        }
        presentMovieQAO(
            card: MovieQAOCard(
                prepared: persisted.prepared, filename: filename,
                savedURL: persisted.savedURL, autoSaved: persisted.savedURL != nil),
            info: finished.info, posterImage: poster.image, snapshot: snapshot,
            bundleURL: finished.bundleURL, transientFileURL: finished.flattenedStagedURL)
        await recordMovie(
            MovieRecordInputs(
                info: finished.info, filename: filename,
                sourceURL: persisted.savedURL ?? finished.flattenedStagedURL,
                thumbnailData: poster.encoded.data,
                bundleURL: finished.bundleURL,
                exportedPath: persisted.savedURL?.path),
            snapshot: snapshot)
        if snapshot.soundsEnabled {
            sound.playCaptureSound()
        }
        if let error = persisted.error {
            let presented = ErrorPresentation.present(error)
            toastNearQAO("\(presented.title) \(presented.message)", style: .warning)
        }
        await teardownRecording()
    }

    /// Output failure preserves both the finalized movie and editable
    /// sources. Only an explicit Discard deletes completed output.
    private func persistRecordingMovie(
        finished: FinishedRecording, filename: String, poster: EncodedImage,
        snapshot: OCSettingsSnapshot, plan: RecordingOutputPlan
    ) async -> PersistedRecording {
        var prepared = PreparedImage(encoded: poster, filename: filename)
        var failure: OCError?
        do {
            prepared = try await pipeline.prepareMovieFile(
                sourceURL: finished.flattenedStagedURL,
                filename: filename, poster: poster)
        } catch let ocError as OCError {
            failure = ocError
        } catch {
            failure = OCError(code: .fileStageFailed, recovery: .chooseDifferentLocation)
        }
        var savedURL: URL?
        if plan.save, prepared.staged != nil {
            do {
                savedURL = try await savePrepared(
                    prepared, kind: .record, filename: filename,
                    folder: snapshot.saveFolderPath,
                    subfolders: snapshot.organizeIntoSubfolders)
            } catch let ocError as OCError {
                failure = ocError
            } catch {
                failure = OCError(code: .outputFailed, recovery: .chooseDifferentLocation)
            }
        }
        return PersistedRecording(prepared: prepared, savedURL: savedURL, error: failure)
    }

    private func resolveMovieFilename(
        snapshot: OCSettingsSnapshot, fileExtension: String
    ) async -> String? {
        let allocated = await allocateCounter(template: snapshot.namingTemplate)
        var stem = NamingTemplates.render(
            snapshot.namingTemplate,
            context: NamingContext(
                date: Date(), counter: allocated,
                appName: frontAppName, windowTitle: "",
                customText: snapshot.customNamingText))
        if stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            stem = NamingTemplates.render(
                NamingTemplates.defaultTemplate,
                context: NamingContext(counter: allocated))
        }
        if snapshot.askForNameAfterCapture {
            let decision = await askForName(stem: stem)
            switch decision {
            case .proceed(let name):
                stem = name.isEmpty ? stem : name
            case .discard, .cancel:
                return nil
            }
        }
        let clean = NamingTemplates.sanitize(stem)
        return clean + "." + fileExtension
    }

    /// Poster frame for the QAO card and history thumbnail: the
    /// measured thumbnail, or a solid fallback when the file has no
    /// extractable frame. Nil only when CoreGraphics itself cannot
    /// allocate a 320×240 bitmap.
    func moviePoster(url: URL) async -> (
        image: CGImage, encoded: EncodedImage
    )? {
        // AVAsset cannot read GIFs as movies: decode only frame 0 through
        // ImageIO so large GIFs never load every frame into memory.
        if url.pathExtension.lowercased() == "gif",
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(source) > 0,
            let first = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let encoded = try? ImageEncoder.encode(first, format: .png, quality: 1)
        {
            return (first, encoded)
        }
        if let thumbnail = await MovieProbe.thumbnail(url: url),
            let encoded = try? ImageEncoder.encode(thumbnail, format: .png, quality: 1)
        {
            return (thumbnail, encoded)
        }
        guard
            let fallback = solidPoster(width: 320, height: 240),
            let encoded = try? ImageEncoder.encode(fallback, format: .png, quality: 1)
        else {
            return nil
        }
        return (fallback, encoded)
    }

    private func solidPoster(width: Int, height: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    func presentMovieQAO(
        card: MovieQAOCard, info: MovieInfo,
        posterImage: CGImage, snapshot: OCSettingsSnapshot,
        bundleURL: URL? = nil, transientFileURL: URL? = nil
    ) {
        let cardPrepared =
            card.savedURL == nil
            ? card.prepared
            : PreparedImage(encoded: card.prepared.encoded, filename: card.filename)
        let item = QAOItem(
            kind: .record, thumbnail: makeThumbnail(posterImage), fullImage: posterImage,
            pixelSize: CGSize(width: info.pixelWidth, height: info.pixelHeight),
            byteCount: info.byteCount, filename: card.filename,
            prepared: cardPrepared, savedURL: card.savedURL, autoSaved: card.autoSaved,
            scale: OCScale(pixelsPerPoint: 1),
            movie: QAOMovie(
                durationSeconds: info.durationSeconds, audioSummary: info.audioSummary,
                bundleURL: bundleURL, transientFileURL: transientFileURL))
        qaoModel.autoCloseSeconds = snapshot.qaoAutoCloseSeconds
        qaoModel.insert(item)
        refreshQAO(
            corner: snapshot.qaoCorner,
            showOnActiveDisplay: snapshot.qaoShowOnActiveDisplay,
            cardSize: snapshot.qaoCardSize)
    }

    /// Removes a discarded recording's outputs: the staged
    /// flattened file and the retained bundle (if any).
    private func discardRecordingOutputs(_ finished: FinishedRecording) async {
        try? FileManager.default.removeItem(at: finished.flattenedStagedURL)
        if let bundle = finished.bundleURL {
            try? FileManager.default.removeItem(at: bundle)
        }
    }

    /// Delivers complete `.recovered` crash survivors staged by
    /// `RecordingReconciler` so no verified take stays stranded.
    func recoverPendingRecordings(studioDocuments: StudioDocumentController?) async {
        let paths = OCPaths.default()
        let survivors = RecordingReconciler.recoveredBundles(stagingRoot: paths.recordingsTemp)
        guard !survivors.isEmpty else {
            return
        }
        let snapshot = await settings.current()
        for bundleURL in survivors {
            await recoverOneRecording(
                bundleURL: bundleURL, paths: paths, snapshot: snapshot, studioDocuments: studioDocuments)
        }
    }

    private func recoverOneRecording(
        bundleURL: URL,
        paths: OCPaths,
        snapshot: OCSettingsSnapshot,
        studioDocuments: StudioDocumentController?
    ) async {
        do {
            let manifest = try SourceBundleReader.loadManifest(bundleURL: bundleURL)
            let decisions = FlattenedDecisions(
                cursor: snapshot.recording.cursorMode,
                clicks: snapshot.recording.clickEnabled ? snapshot.recording.clickStyle : nil,
                keysVisible: snapshot.recording.keyDisplayEnabled,
                keysShortcutsOnly: snapshot.recording.keyDisplayMode == .modifiersOnly,
                keyTheme: snapshot.recording.keyDisplayTheme,
                camera: manifest.hasCameraTrack ? CameraEditDecision() : nil)
            let stagedOutput = paths.recordingsTemp.appendingPathComponent(
                "\(UUID().uuidString).flattened.mp4")
            try await FlattenedExporter.export(
                bundleURL: bundleURL, decisions: decisions, outputURL: stagedOutput)
            var info = try await MovieProbe.probe(url: stagedOutput)
            info.hasMicAudio = manifest.hasMicTrack
            info.hasSystemAudio = manifest.hasSystemTrack
            info.hasCameraTrack = manifest.hasCameraTrack
            let retain = snapshot.recording.retainEditableSources && snapshot.historyRetention != .off
            let committedBundle: URL?
            if retain {
                committedBundle = try await RecordingReconciler.commitRecoveredBundle(
                    at: bundleURL, retainedRoot: paths.sources)
            } else {
                try? FileManager.default.removeItem(at: bundleURL)
                committedBundle = nil
            }
            let finished = FinishedRecording(
                bundleURL: committedBundle, flattenedStagedURL: stagedOutput, info: info,
                flavor: .mp4, duration: manifest.outputDuration,
                droppedVideo: manifest.droppedVideoFrames,
                droppedAudio: manifest.droppedAudioBuffers,
                droppedCamera: manifest.droppedCameraFrames,
                idleVideo: manifest.idleVideoFrames, pauseCount: 0)
            let selection = RecordingSetupSelection(
                prefs: snapshot.recording, target: .display(index: 0, name: nil))
            await deliverRecording(finished, selection: selection)
        } catch {
            guard let studioDocuments else {
                return
            }
            if await studioDocuments.openBundle(
                bundleURL, filename: bundleURL.deletingPathExtension().lastPathComponent)
            {
                try? FileManager.default.removeItem(at: bundleURL)
            }
        }
    }
}
