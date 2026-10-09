import AppKit
import Foundation
import OCCore

/// Clipboard output (IO-02): flattened image bytes or a prepared file
/// reference. Both are explicit Copy actions or visibly configured
/// after-capture rules — never ambient writes.
public struct ClipboardService: Sendable {
    public init() {}

    /// Publishes standard raster representations (TIFF + PNG) so the
    /// widest range of target apps can paste the image.
    @discardableResult
    public func copyImage(pngData: Data, tiffData: Data? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // One item with both representations: separate items are separate
        // paste elements, so multi-item targets would paste the image twice.
        let item = NSPasteboardItem()
        if let tiff = tiffData ?? NSImage(data: pngData)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        item.setData(pngData, forType: .png)
        return pasteboard.writeObjects([item])
    }

    /// Publishes a real prepared file URL (copy-file semantics).
    @discardableResult
    public func copyFile(url: URL) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    /// Publishes recognized text (OCR-02 result delivery).
    @discardableResult
    public func copyText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([text as NSString])
    }

    /// Reads an image from the clipboard for text-from-clipboard
    /// capture. Prefers PNG, falls back to TIFF.
    public func imageDataFromClipboard() -> Data? {
        let pasteboard = NSPasteboard.general
        if let png = pasteboard.data(forType: .png) {
            return png
        }
        return pasteboard.data(forType: .tiff)
    }
}

/// Finder integration: reveal, trash, and open for saved captures.
public struct FinderService: Sendable {
    public init() {}

    public func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls as [URL])
    }

    /// Opens files in their default app (movie playback). Returns the
    /// URLs that were handed off; failures stay silent like reveal.
    @discardableResult
    public func open(_ urls: [URL]) -> [URL] {
        urls.filter { NSWorkspace.shared.open($0) }
    }

    /// Moves files to the Trash. Returns the URLs that were trashed;
    /// failures are reported per URL so partial success stays visible.
    @discardableResult
    public func trash(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil
        }
    }
}
