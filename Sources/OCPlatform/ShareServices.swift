import AppKit
import Foundation
import OCCore

/// Share-out through the system share picker (IO-05). Callers pass
/// prepared flattened output (a staged file URL or flattened image
/// bytes); this service never reaches back into documents or history,
/// so redacted sources cannot leak through sharing.
public struct ShareService: Sendable {
    public init() {}

    /// Presents the picker for a prepared file, anchored to `view`.
    /// Returns false when the picker cannot be shown.
    @MainActor
    @discardableResult
    public func showFile(_ url: URL, from view: NSView) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        return true
    }

    /// Presents the picker for flattened image bytes, anchored to
    /// `view`. Returns false for empty or undecodable payloads.
    @MainActor
    @discardableResult
    public func showImageData(_ data: Data, from view: NSView) -> Bool {
        guard !data.isEmpty, NSImage(data: data) != nil else {
            return false
        }
        let picker = NSSharingServicePicker(items: [data as NSData])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        return true
    }
}

/// Validates an incoming Services pasteboard payload (IO-05): image
/// file URLs or TIFF image data. System services chosen by the user may
/// communicate externally; OpenCapture itself initiates no networking.
public enum ServicesPayload {
    public enum Validated: Sendable, Equatable {
        case files([URL])
        case tiff(Data)
    }

    /// Validates file URLs from an NSFilenames pasteboard: local files
    /// with image extensions only. Returns the usable subset.
    public static func validateFiles(_ urls: [URL]) -> [URL] {
        urls.filter { SupportedMediaTypes.isImageFile($0) }
    }

    /// Validates TIFF data from an image pasteboard. Returns nil for
    /// empty or undecodable payloads.
    public static func validateTIFF(_ data: Data) -> Data? {
        guard !data.isEmpty, NSImage(data: data) != nil else {
            return nil
        }
        return data
    }
}
