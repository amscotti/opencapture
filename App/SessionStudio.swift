import AppKit
import Foundation
import OCCore
import OCUIOverlay

/// Studio open handlers, injected by the composition root (which
/// owns the Studio document controller).
struct StudioOpenHandlers {
    /// Opens a history Studio project working copy.
    var historyProject: ((URL) -> Void)?
    /// Opens a retained recording bundle (movie cards).
    var bundle: ((URL, String) -> Void)?
    /// Opens a flat movie file (trims/imports).
    var movie: ((URL, String) -> Void)?
}

/// QAO movie-card entry into Studio: cards with a retained bundle
/// open full projects; trims and imports without bundles open as
/// flat projects (trim/manual zoom/background only).
extension SessionController {
    func openStudioFromCard(item: QAOItem?) {
        guard let item, item.isMovie else {
            return
        }
        if let bundle = item.movie?.bundleURL, FileManager.default.fileExists(atPath: bundle.path) {
            studioOpen?.bundle?(bundle, item.filename)
            return
        }
        guard let url = item.savedURL ?? item.prepared.staged?.fileURL else {
            return
        }
        studioOpen?.movie?(url, item.filename)
    }
}
