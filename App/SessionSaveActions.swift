import AppKit
import Foundation
import OCCapture
import OCCore
import OCExport
import OCSettings
import OCUIOverlay
import UniformTypeIdentifiers

/// Card save flows for the live session: quick save, Save As, rename,
/// and Retina-to-1x replacement.
extension SessionController {
    // MARK: - Saving

    /// Commits a prepared file to its resolved destination and returns
    /// the final URL.
    func savePrepared(
        _ prepared: PreparedImage, kind: CaptureKind, filename: String, folder: String?, subfolders: Bool
    ) async throws -> URL {
        var directory = ExportDestination.saveFolder(configuredPath: folder)
        if let sub = ExportDestination.subfolder(kind: kind, enabled: subfolders) {
            directory = directory.appendingPathComponent(sub, isDirectory: true)
        }
        let destination = ExportDestination.uniqueURL(in: directory, filename: filename)
        try await pipeline.commit(prepared, to: destination)
        return destination
    }

    /// Quick Save for a card: commits its lease, or re-stages from the
    /// retained source when the lease is already consumed.
    func saveItem(_ item: QAOItem) async throws -> URL {
        let snapshot = await settings.current()
        if let saved = item.savedURL, FileManager.default.fileExists(atPath: saved.path) {
            return saved
        }
        if let staged = item.prepared.staged,
            FileManager.default.fileExists(atPath: staged.fileURL.path)
        {
            let url = try await savePrepared(
                item.prepared, kind: item.kind, filename: item.filename,
                folder: snapshot.saveFolderPath, subfolders: snapshot.organizeIntoSubfolders)
            qaoModel.markSaved(id: item.id, url: url, auto: false)
            return url
        }
        // A movie card without its staged file cannot re-stage from
        // the poster: saving the thumbnail under a .mp4/.gif name
        // would lie about the content.
        if item.isMovie {
            if let source = item.movie?.transientFileURL,
                FileManager.default.fileExists(atPath: source.path)
            {
                let prepared = try await pipeline.prepareMovieFile(
                    sourceURL: source, filename: item.filename, poster: item.prepared.encoded)
                let url = try await savePrepared(
                    prepared, kind: item.kind, filename: item.filename,
                    folder: snapshot.saveFolderPath, subfolders: snapshot.organizeIntoSubfolders)
                qaoModel.markSaved(id: item.id, url: url, auto: false)
                return url
            }
            throw OCError(code: .fileNotFound, details: ["file": item.filename])
        }
        let prepared = try await pipeline.stageImage(encoded: item.prepared.encoded, filename: item.filename)
        let url = try await savePrepared(
            prepared, kind: item.kind, filename: item.filename,
            folder: snapshot.saveFolderPath, subfolders: snapshot.organizeIntoSubfolders)
        qaoModel.markSaved(id: item.id, url: url, auto: false)
        return url
    }

    func saveAs(item: QAOItem) {
        if item.isMovie {
            saveMovieAs(item: item)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.filename
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Task {
            do {
                let snapshot = await settings.current()
                // The panel lets the user change the extension; the bytes
                // must match what they chose, not the settings default.
                let format = ExportImageFormat(fileExtension: url.pathExtension) ?? snapshot.imageFormat
                let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
                let prepared = try await pipeline.prepareFile(
                    image: try item.resolvedImage(),
                    filename: url.lastPathComponent,
                    format: format, quality: quality)
                try await pipeline.commit(prepared, to: url)
                qaoModel.markSaved(id: item.id, url: url, auto: false)
                qaoModel.applyRename(id: item.id, filename: url.lastPathComponent)
                toastNearQAO(OCOverlayStrings.saved)
            } catch let ocError as OCError {
                AlertPresenter.show(ocError)
            } catch {
                AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
            }
        }
    }

    /// Save As for a movie card: copies the movie bytes (never the
    /// poster) under the card's own type. The staged lease stays put
    /// so a later quick Save still commits the original bytes.
    func saveMovieAs(item: QAOItem) {
        guard let source = dragFile(for: item) else {
            AlertPresenter.show(OCError(code: .fileNotFound, details: ["file": item.filename]))
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.filename
        let ownType = UTType(filenameExtension: (item.filename as NSString).pathExtension)
        panel.allowedContentTypes = ownType.map { [$0] } ?? [.mpeg4Movie]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Task {
            do {
                let prepared = try await pipeline.prepareMovieFile(
                    sourceURL: source, filename: url.lastPathComponent, poster: item.prepared.encoded)
                try await pipeline.commit(prepared, to: url)
                qaoModel.markSaved(id: item.id, url: url, auto: false)
                qaoModel.applyRename(id: item.id, filename: url.lastPathComponent)
                toastNearQAO(OCOverlayStrings.saved)
            } catch let error as OCError {
                AlertPresenter.show(error)
            } catch {
                AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
            }
        }
    }

    func rename(item: QAOItem) {
        // A dedicated controller: `naming` may hold the pending
        // ask-for-name result of an in-flight capture, and showing a
        // rename on it would resolve that result as cancel — silently
        // discarding the just-taken capture.
        let renameDialog = NamingDialogController()
        activeRenames.append(renameDialog)
        renameDialog.show(style: .rename, initialName: item.filename) { [weak self, weak renameDialog] outcome in
            if let index = self?.activeRenames.firstIndex(where: { $0 === renameDialog }) {
                self?.activeRenames.remove(at: index)
            }
            guard let self, case .proceed(let name) = outcome else {
                return
            }
            Task { [weak self] in
                await self?.applyRename(item: item, name: name)
            }
        }
    }

    func applyRename(item: QAOItem, name: String) async {
        let clean = NamingTemplates.sanitize(name)
        guard !clean.isEmpty else {
            return
        }
        // The card's bytes are already encoded: a rename keeps the
        // current extension and never changes or drops it, so the name
        // cannot lie about the content.
        let currentExtension = (item.filename as NSString).pathExtension
        let stem = (clean as NSString).deletingPathExtension
        let final = currentExtension.isEmpty ? clean : stem + "." + currentExtension
        guard final != item.filename else {
            return
        }
        if let url = item.savedURL {
            let renamed = url.deletingLastPathComponent().appendingPathComponent(final)
            do {
                try FileManager.default.moveItem(at: url, to: renamed)
                qaoModel.markSaved(id: item.id, url: renamed, auto: item.autoSaved)
            } catch {
                AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
                return
            }
        }
        removeDragFile(for: item.id)
        qaoModel.applyRename(id: item.id, filename: final)
    }

    func scaleTo1x(item: QAOItem) async throws {
        guard item.scale.pixelsPerPoint > 1 else {
            return
        }
        let downscaled = CaptureColor.downscaleTo1x(try item.resolvedImage(), sourceScale: item.scale)
        let snapshot = await settings.current()
        let format = item.prepared.encoded.format
        let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
        var stem = (item.filename as NSString).deletingPathExtension
        if stem.hasSuffix("@2x") {
            stem.removeLast(3)
        }
        let filename = stem + "." + format.fileExtension
        let prepared = try await pipeline.prepareFile(
            image: downscaled, filename: filename,
            format: format, quality: quality)
        release(item: item)
        qaoModel.replaceImage(
            id: item.id, fullImage: downscaled, thumbnail: makeThumbnail(downscaled),
            prepared: prepared, scale: OCScale(pixelsPerPoint: 1))
        qaoModel.applyRename(id: item.id, filename: filename)
    }
}
