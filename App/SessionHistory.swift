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
import OCText
import OCUIEditor
import OCUIOverlay

/// Movie recording inputs for `recordMovie`: measured facts plus
/// the source file, thumbnail, linked bundle, and export path.
struct MovieRecordInputs {
    var info: MovieInfo
    var filename: String
    var sourceURL: URL
    var thumbnailData: Data
    var bundleURL: URL?
    var exportedPath: String?
}

/// History recording, history-browser actions, and URL-direct
/// capture for the live session. Pin, share, print, and overlay-hide
/// flows live in SessionPins.swift; the composition root wires both to
/// the history browser, menus, hotkeys, Services, and URL commands.
extension SessionController {
    // MARK: - History recording

    /// Records a delivered capture. Retention `off` skips silently (the
    /// store would refuse); other failures log without failing the
    /// already-delivered capture.
    func recordCapture(
        output: CaptureCoordinator.Output, encodedData: Data, filename: String,
        savedURL: URL?, snapshot: OCSettingsSnapshot
    ) async {
        guard let history = historyStore, snapshot.historyRetention != .off else {
            return
        }
        await history.setRetention(snapshot.historyRetention)
        let kind: HistoryItemKind = output.kind == .scroll ? .scroll : .screenshot
        let draft = HistoryDraft(
            kind: kind, captureKind: output.kind,
            displayName: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent,
            filename: filename, sourceApp: frontAppName.isEmpty ? nil : frontAppName,
            asset: .image(data: encodedData, image: output.image),
            exportedPath: savedURL?.path)
        do {
            _ = try await history.record(draft)
        } catch {
            OCLog.capture.error("history record failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Records a delivered screen recording. The store copies the movie
    /// file with its measured facts; the retained bundle is linked, not
    /// copied, and dies with the entry. Failures log without failing the
    /// already-delivered recording.
    func recordMovie(_ inputs: MovieRecordInputs, snapshot: OCSettingsSnapshot) async {
        guard let history = historyStore, snapshot.historyRetention != .off else {
            // No entry will ever own the bundle: remove it now so a
            // recording without history cannot orphan its sources.
            if let bundleURL = inputs.bundleURL {
                try? FileManager.default.removeItem(at: bundleURL)
            }
            return
        }
        await history.setRetention(snapshot.historyRetention)
        let draft = HistoryDraft(
            kind: .recording, captureKind: .record,
            displayName: URL(fileURLWithPath: inputs.filename).deletingPathExtension().lastPathComponent,
            filename: inputs.filename, sourceApp: frontAppName.isEmpty ? nil : frontAppName,
            asset: .movie(
                sourceURL: inputs.sourceURL, pixelWidth: inputs.info.pixelWidth,
                pixelHeight: inputs.info.pixelHeight,
                durationSeconds: inputs.info.durationSeconds, audioSummary: inputs.info.audioSummary,
                thumbnailData: inputs.thumbnailData),
            exportedPath: inputs.exportedPath,
            retainedBundlePath: inputs.bundleURL?.path)
        do {
            _ = try await history.record(draft)
        } catch {
            if let bundleURL = inputs.bundleURL {
                try? FileManager.default.removeItem(at: bundleURL)
            }
            OCLog.capture.error("history record failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Records an accepted editor import (HIST-05). The source path is
    /// the dedupe key, so a double-fired open event records once.
    func recordImport(_ record: ImportedRecord, snapshot: OCSettingsSnapshot) async {
        guard let history = historyStore, snapshot.historyRetention != .off else {
            return
        }
        await history.setRetention(snapshot.historyRetention)
        let draft: HistoryDraft
        switch record.kind {
        case .image:
            guard let data = record.imageData, let image = Self.decodeImage(data) else {
                return
            }
            draft = HistoryDraft(
                kind: .importImage, displayName: record.name,
                filename: record.sourceURL.lastPathComponent, sourceApp: nil,
                asset: .image(data: data, image: image),
                exportedPath: record.sourceURL.path, dedupeKey: record.sourceURL.path)
        case .project:
            draft = HistoryDraft(
                kind: .project, displayName: record.name,
                filename: record.sourceURL.lastPathComponent, sourceApp: nil,
                asset: .project(sourceURL: record.sourceURL, thumbnailData: record.thumbnailData),
                exportedPath: record.sourceURL.path, dedupeKey: record.sourceURL.path)
        }
        do {
            _ = try await history.record(draft)
        } catch {
            OCLog.capture.error("history import record failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - History actions (HIST-02/03/04)

    func historyEntries() async -> [HistoryEntry] {
        guard let history = historyStore else {
            return []
        }
        return await history.entries(pageSize: Int.max)
    }

    func historyThumbnail(id: UUID) async -> NSImage? {
        guard let history = historyStore,
            let data = try? await history.thumbnailData(id: id)
        else {
            return nil
        }
        return NSImage(data: data)
    }

    /// Opens an entry: images decode into the editor, projects open
    /// from a Temp duplicate so the history-owned copy stays pristine.
    func historyAnnotate(entry: HistoryEntry) async {
        guard let history = historyStore else {
            return
        }
        do {
            switch entry.kind {
            case .screenshot, .scroll, .importImage:
                let data = try await history.originalData(id: entry.id)
                guard let image = Self.decodeImage(data) else {
                    AlertPresenter.show(OCError(code: .historyCorrupt))
                    return
                }
                onAnnotateHistoryImage?(image, entry.displayName)
            case .project:
                let working = try await stagedProjectCopy(id: entry.id, displayName: entry.displayName, from: history)
                onOpenHistoryProject?(working)
            case .studio:
                let working = try await stagedProjectCopy(id: entry.id, displayName: entry.displayName, from: history)
                studioOpen?.historyProject?(working)
            case .recording:
                AlertPresenter.show(OCError(code: .historyKindUnavailable))
            }
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
        }
    }

    private func stagedProjectCopy(id: UUID, displayName: String, from history: HistoryStore) async throws -> URL {
        let owned = try await history.originalURL(id: id)
        let raw =
            displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = raw.isEmpty ? id.uuidString : raw
        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-open-\(id.uuidString)", isDirectory: true)
        try? FileManager.default.removeItem(at: stagingRoot)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let working = stagingRoot.appendingPathComponent("\(safeName).ocproj", isDirectory: true)
        try FileManager.default.copyItem(at: owned, to: working)
        return working
    }

    func historyCopy(entry: HistoryEntry) async {
        guard historyStore != nil else {
            return
        }
        do {
            switch entry.kind {
            case .screenshot, .scroll, .importImage:
                try await historyCopyImage(entry: entry)
            case .project, .studio:
                try await historyCopyFile(entry: entry, toast: false)
            case .recording:
                try await historyCopyFile(entry: entry, toast: true)
            }
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
        }
    }

    /// Copies an image entry's decoded bytes to the clipboard.
    private func historyCopyImage(entry: HistoryEntry) async throws {
        guard let history = historyStore else {
            return
        }
        let data = try await history.originalData(id: entry.id)
        guard let image = Self.decodeImage(data) else {
            AlertPresenter.show(OCError(code: .historyCorrupt))
            return
        }
        if copyImageBytes(image) {
            toastNearQAO(OCOverlayStrings.copied)
        }
    }

    /// Copies a project/recording entry's owned file to the
    /// clipboard, toasting for recordings.
    private func historyCopyFile(entry: HistoryEntry, toast: Bool) async throws {
        guard let history = historyStore else {
            return
        }
        let owned = try await history.originalURL(id: entry.id)
        if !clipboard.copyFile(url: owned) {
            AlertPresenter.show(OCError(code: .clipboardFailed, recovery: .retry))
        } else if toast {
            toastNearQAO(OCOverlayStrings.copied)
        }
    }

    func historyReveal(entry: HistoryEntry) {
        if let exported = entry.exportedPath,
            FileManager.default.fileExists(atPath: exported)
        {
            finder.reveal([URL(fileURLWithPath: exported)])
            return
        }
        guard let history = historyStore else {
            return
        }
        Task {
            if let owned = try? await history.originalURL(id: entry.id) {
                finder.reveal([owned])
            }
        }
    }

    /// Restores an entry (HIST-02): rehydrates a missing export, then
    /// presents the image as a card. Annotation projects open in the
    /// editor, Studio projects open in Studio; recordings return as
    /// movie cards.
    func historyRestore(entry: HistoryEntry) async {
        guard let history = historyStore else {
            return
        }
        if entry.kind == .project || entry.kind == .studio {
            if entry.exportedPath != nil {
                _ = try? await history.rehydrate(id: entry.id)
            }
            await historyAnnotate(entry: entry)
            return
        }
        if entry.kind == .recording {
            await historyRestoreMovie(entry: entry)
            return
        }
        do {
            if entry.exportedPath != nil {
                _ = try await history.rehydrate(id: entry.id)
            }
            let data = try await history.originalData(id: entry.id)
            guard let image = Self.decodeImage(data) else {
                AlertPresenter.show(OCError(code: .historyCorrupt))
                return
            }
            let snapshot = await settings.current()
            let format =
                ExportImageFormat(fileExtension: URL(fileURLWithPath: entry.filename).pathExtension) ?? .png
            let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
            let prepared = try await pipeline.prepareFile(
                image: image, filename: entry.filename, format: format, quality: quality)
            let savedURL: URL? = {
                guard let path = entry.exportedPath else {
                    return nil
                }
                let url = URL(fileURLWithPath: path)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            }()
            presentQAO(
                QAOPresentation(
                    output: CaptureCoordinator.Output(
                        kind: entry.captureKind ?? .area, image: image, scale: .one, window: nil),
                    prepared: prepared, filename: entry.filename,
                    savedURL: savedURL, autoSaved: savedURL != nil, snapshot: snapshot))
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
        }
    }

    /// Runs recognition on an entry image (history OCR): the panel
    /// presents the text and the invocation copies it.
    func historyOCR(entry: HistoryEntry) async {
        guard let history = historyStore else {
            return
        }
        switch entry.kind {
        case .screenshot, .scroll, .importImage:
            break
        case .project, .recording, .studio:
            AlertPresenter.show(OCError(code: .historyKindUnavailable))
            return
        }
        do {
            let data = try await history.originalData(id: entry.id)
            guard let image = Self.decodeImage(data) else {
                AlertPresenter.show(OCError(code: .historyCorrupt))
                return
            }
            try await recognizeAndPresent(image: image, snapshot: await settings.current())
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .textRecognitionFailed))
        }
    }

    func historyRename(entry: HistoryEntry, name: String) async {
        guard let history = historyStore else {
            return
        }
        do {
            try await history.rename(id: entry.id, displayName: name)
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
        }
    }

    func historyDelete(entries: [HistoryEntry]) async {
        guard let history = historyStore else {
            return
        }
        for entry in entries {
            await history.delete(id: entry.id)
        }
    }

    func historyClear() async {
        guard let history = historyStore else {
            return
        }
        await history.clear()
    }
}
