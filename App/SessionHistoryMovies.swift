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

/// Recording-entry history actions for the live session: open
/// in the default player and restore as a movie card.
extension SessionController {
    /// Opens a recording entry in the default player: the export when
    /// it still exists, else the store's owned copy.
    func historyOpenMovie(entry: HistoryEntry) async {
        if let exported = entry.exportedPath,
            FileManager.default.fileExists(atPath: exported)
        {
            finder.open([URL(fileURLWithPath: exported)])
            return
        }
        guard let history = historyStore else {
            return
        }
        if let owned = try? await history.originalURL(id: entry.id) {
            finder.open([owned])
        }
    }

    /// Restores a recording entry as a movie card: rehydrates a
    /// missing export, then re-measures the owned copy so the card
    /// shows facts, never stale estimates.
    func historyRestoreMovie(entry: HistoryEntry) async {
        guard let history = historyStore else {
            return
        }
        do {
            if entry.exportedPath != nil {
                _ = try await history.rehydrate(id: entry.id)
            }
            let owned = try await history.originalURL(id: entry.id)
            let info = try await MovieProbe.probe(url: owned)
            guard let poster = await moviePoster(url: owned) else {
                AlertPresenter.show(OCError(code: .historyCorrupt))
                return
            }
            let prepared = try await pipeline.prepareMovieFile(
                sourceURL: owned, filename: entry.filename, poster: poster.encoded)
            let savedURL: URL? = {
                guard let path = entry.exportedPath else {
                    return nil
                }
                let url = URL(fileURLWithPath: path)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            }()
            let bundleURL = entry.retainedBundlePath.map { URL(fileURLWithPath: $0) }
            presentMovieQAO(
                card: MovieQAOCard(
                    prepared: prepared, filename: entry.filename,
                    savedURL: savedURL, autoSaved: savedURL != nil),
                info: info, posterImage: poster.image,
                snapshot: await settings.current(),
                bundleURL: bundleURL)
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .historyCorrupt))
        }
    }
}
