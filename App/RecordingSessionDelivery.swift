import AppKit
import CoreGraphics
import Foundation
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
        // AVAsset cannot read GIFs as movies: the poster is the
        // first decoded frame, never a blank fallback.
        if url.pathExtension.lowercased() == "gif",
            let decoded = try? GIFDecoder.decode(url: url),
            let first = decoded.frames.first,
            let encoded = try? ImageEncoder.encode(first.image, format: .png, quality: 1)
        {
            return (first.image, encoded)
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
}
