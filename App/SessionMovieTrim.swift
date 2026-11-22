import AppKit
import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCExport
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCUIOverlay
import OCUIRecording

/// Cross-thread trim cancel flag: the panel sets it on the main
/// actor, the trimmer polls it from its own task. Explicitly
/// nonisolated (the app target defaults to MainActor); the lock
/// guards every access.
final class TrimCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var flag = false

    nonisolated func request() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    nonisolated var requested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    /// Builds a box plus its poll closure in a nonisolated context so
    /// the closure is a valid `@Sendable` capture.
    nonisolated static func makePair() -> (TrimCancelBox, @Sendable () -> Bool) {
        let box = TrimCancelBox()
        return (box, { box.requested })
    }
}

/// Measured facts for one trimmable file (movie or GIF).
struct MovieFacts {
    var info: MovieInfo
    var poster: CGImage
    var encoded: EncodedImage
}

/// Movie trim and REC-14 import flows: a QAO movie card trims into a
/// new card, and external movies open for trimming with the full
/// range selected (accepting the range imports the file as-is). Trim
/// results and imports land as unsaved cards with history entries.
extension SessionController {
    // MARK: - Movie card actions

    /// Routes movie-only QAO actions (playback, trim, Studio).
    func runMovieAction(_ action: QAOAction, item: QAOItem?) {
        switch action {
        case .playMovie:
            playMovieCard(item: item)
        case .trim:
            trimMovieCard(item: item)
        case .openInStudio:
            openStudioFromCard(item: item)
        default:
            return
        }
    }

    /// Plays a movie card in the default player: the saved file, else
    /// the staged file. A card with no file on disk stays put.
    func playMovieCard(item: QAOItem?) {
        guard let item, let url = item.savedURL ?? item.prepared.staged?.fileURL else {
            return
        }
        finder.open([url])
    }

    // MARK: - Trim entry

    /// QAO Trim on a movie card. Non-movie cards never offer the
    /// action; the guard keeps a misrouted call silent.
    func trimMovieCard(item: QAOItem?) {
        guard let item, item.isMovie else {
            return
        }
        guard let url = dragFile(for: item) else {
            AlertPresenter.show(OCError(code: .fileNotFound, details: ["file": item.filename]))
            return
        }
        Task {
            await openTrimPanel(sourceURL: url, filename: item.filename, isImport: false)
        }
    }

    /// REC-14 import: an external movie opens for trimming. The panel
    /// is the import surface: full range imports, a subrange trims.
    func importMovie(url: URL) {
        Task {
            await openTrimPanel(sourceURL: url, filename: url.lastPathComponent, isImport: true)
        }
    }

    // MARK: - Panel

    private func openTrimPanel(sourceURL: URL, filename: String, isImport: Bool) async {
        // One trim at a time: a second request waits for the panel.
        guard trimPanel == nil else {
            return
        }
        let facts: MovieFacts
        do {
            facts = try await movieFacts(url: sourceURL)
        } catch let ocError as OCError {
            AlertPresenter.show(ocError)
            return
        } catch {
            AlertPresenter.show(OCError(code: .projectCorrupt, details: ["reason": "movie-unreadable"]))
            return
        }
        guard facts.info.durationSeconds > 0 else {
            AlertPresenter.show(OCError(code: .projectCorrupt, details: ["reason": "movie-empty"]))
            return
        }
        let model = TrimPanelModel(
            filename: filename, durationSeconds: facts.info.durationSeconds, isImport: isImport)
        let panel = FloatingPanelController<TrimView>()
        trimPanel = panel
        trimModel = model
        model.onTrim = { [weak self] start, end in
            Task { [weak self] in
                await self?.runTrim(
                    sourceURL: sourceURL, filename: filename, isImport: isImport,
                    start: start, end: end)
            }
        }
        model.onCancel = { [weak self] in
            self?.trimPanelCancelled()
        }
        panel.onClose = { [weak self] in
            Task { @MainActor [weak self] in
                self?.trimCancelBox?.request()
                self?.closeTrimPanel()
            }
        }
        panel.show(
            content: TrimView(model: model),
            size: NSSize(width: 420, height: 300),
            title: isImport ? OCAppStrings.trimImportTitle : OCAppStrings.trimTitle)
    }

    /// Cancel from the panel: requests trim cancellation while a trim
    /// runs, closes the panel otherwise.
    private func trimPanelCancelled() {
        if trimModel?.isTrimming == true {
            trimCancelBox?.request()
        } else {
            closeTrimPanel()
        }
    }

    private func closeTrimPanel() {
        trimPanel?.dismiss()
        trimPanel = nil
        trimModel = nil
        trimCancelBox = nil
    }

    // MARK: - Trim run

    private func runTrim(
        sourceURL: URL, filename: String, isImport: Bool, start: Double, end: Double
    ) async {
        guard let model = trimModel else {
            return
        }
        // Full range needs no re-encode: imports land as-is, and a
        // card trim of the whole file is a no-op.
        if model.isFullRange {
            if isImport {
                await deliverTrimmedMovie(fileURL: sourceURL, filename: filename)
            }
            closeTrimPanel()
            return
        }
        model.setTrimming(true)
        let (cancelBox, isCancelled) = TrimCancelBox.makePair()
        trimCancelBox = cancelBox
        let isGIF = sourceURL.pathExtension.lowercased() == "gif"
        let destination = trimDestination(filename: filename)
        do {
            let progress: @Sendable (Double) -> Void = { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.trimModel?.setProgress(value)
                }
            }
            if isGIF {
                try await MediaTrimmer.trimGIF(
                    source: sourceURL, destination: destination, start: start, end: end,
                    progress: progress, isCancelled: isCancelled)
            } else {
                try await MediaTrimmer.trimMovie(
                    source: sourceURL, destination: destination, start: start, end: end,
                    progress: progress, isCancelled: isCancelled)
            }
            await deliverTrimmedMovie(
                fileURL: destination, filename: trimmedFilename(filename))
            try? FileManager.default.removeItem(at: destination)
            closeTrimPanel()
        } catch let ocError as OCError {
            try? FileManager.default.removeItem(at: destination)
            closeTrimPanel()
            // Cancellation is silent; failures alert.
            if ocError.code != .recordingCancelled {
                AlertPresenter.show(ocError)
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            closeTrimPanel()
            AlertPresenter.show(OCError(code: .trimFailed, recovery: .retry))
        }
    }

    /// Delivers a trimmed or imported file as an unsaved movie card
    /// with a history entry. History copies the file, so temp results
    /// are safe to remove after this returns.
    private func deliverTrimmedMovie(fileURL: URL, filename: String) async {
        let snapshot = await settings.current()
        let facts: MovieFacts
        do {
            facts = try await movieFacts(url: fileURL)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
            return
        }
        do {
            let prepared = try await pipeline.prepareMovieFile(
                sourceURL: fileURL, filename: filename, poster: facts.encoded)
            presentMovieQAO(
                card: MovieQAOCard(
                    prepared: prepared, filename: filename,
                    savedURL: nil, autoSaved: false),
                info: facts.info, posterImage: facts.poster,
                snapshot: snapshot)
            await recordMovie(
                MovieRecordInputs(
                    info: facts.info, filename: filename, sourceURL: fileURL,
                    thumbnailData: facts.encoded.data, bundleURL: nil,
                    exportedPath: nil),
                snapshot: snapshot)
        } catch let ocError as OCError {
            AlertPresenter.show(ocError)
        } catch {
            AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
        }
    }

    // MARK: - Facts and names

    /// Measured facts for a movie or GIF file. GIFs decode through
    /// ImageIO (AVAsset cannot read them as movies); everything else
    /// probes through AVFoundation.
    private func movieFacts(url: URL) async throws -> MovieFacts {
        if url.pathExtension.lowercased() == "gif" {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw OCError(code: .encodeFailed, details: ["stage": "gif-open"])
            }
            let count = CGImageSourceGetCount(source)
            guard count > 0, let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw OCError(code: .projectCorrupt, details: ["reason": "gif-empty"])
            }
            var duration = 0.0
            for index in 0..<count {
                let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let frameGIF = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay =
                    frameGIF?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                    ?? frameGIF?[kCGImagePropertyGIFDelayTime] as? Double
                    ?? 0.1
                duration += delay
            }
            guard let encoded = try? ImageEncoder.encode(first, format: .png, quality: 1) else {
                throw OCError(code: .encodeFailed, details: ["stage": "gif-poster"])
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let byteCount = (attributes?[.size] as? Int) ?? 0
            return MovieFacts(
                info: MovieInfo(
                    durationSeconds: duration, byteCount: byteCount,
                    pixelWidth: first.width, pixelHeight: first.height),
                poster: first, encoded: encoded)
        }
        let info = try await MovieProbe.probe(url: url)
        guard let poster = await moviePoster(url: url) else {
            throw OCError(code: .historyCorrupt)
        }
        return MovieFacts(info: info, poster: poster.image, encoded: poster.encoded)
    }

    private func trimDestination(filename: String) -> URL {
        let temp = OCPaths.default().temp
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        return ExportDestination.uniqueURL(in: temp, filename: filename)
    }

    private func trimmedFilename(_ filename: String) -> String {
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        let suffixed = stem.isEmpty ? "trimmed" : stem + " (trimmed)"
        return ext.isEmpty ? suffixed : suffixed + "." + ext
    }
}
