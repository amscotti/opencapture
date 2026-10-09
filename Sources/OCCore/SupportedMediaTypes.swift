import Foundation

/// Canonical openable-type vocabulary (WF-10): image extensions,
/// movie extensions, the project extension, and URL predicates. Every
/// import surface — the editor router, file pickers, Services
/// payloads, URL commands, and pin drops — consults this enum, so an
/// accepted type in one place is accepted everywhere. Movies route to
/// the recording import/trim path, never to the image editor or pins.
public enum SupportedMediaTypes {
    /// Lowercased image extensions accepted from Finder, drops,
    /// Services payloads, and local URL commands.
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "bmp", "gif",
    ]

    /// Lowercased movie extensions accepted for import/trim (REC-14).
    public static let movieExtensions: Set<String> = ["mp4", "m4v", "mov"]

    public static let projectExtension = "ocproj"

    /// True for local image files (pin drops, Services payloads).
    public static func isImageFile(_ url: URL) -> Bool {
        url.isFileURL && imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// True for local movie files (recording import/trim only).
    public static func isMovieFile(_ url: URL) -> Bool {
        url.isFileURL && movieExtensions.contains(url.pathExtension.lowercased())
    }

    /// True for URLs the import router can open (images, movies,
    /// projects). GIF stays an image kind; trim/re-encode of GIFs
    /// runs through the recording GIF path.
    public static func isOpenable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == projectExtension || imageExtensions.contains(ext)
            || movieExtensions.contains(ext)
    }
}
