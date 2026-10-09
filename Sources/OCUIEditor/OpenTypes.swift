import Foundation
import OCCore
import UniformTypeIdentifiers

/// Pasteboard-friendly openable types (WF-10). Extension strings and
/// URL predicates live in `SupportedMediaTypes` (OCCore); this enum
/// adds the `UTType` forms pickers need. The import router, the file
/// picker, and clipboard import all funnel through these definitions.
/// `project.yml` mirrors the image/project/movie document declarations
/// as bundle metadata (it cannot import code); the comment there
/// points here.
public enum SupportedOpenTypes {
    /// Pasteboard-friendly content types for pickers.
    public static var imageContentTypes: [UTType] {
        [.png, .jpeg, .heic, .tiff, .bmp, .gif]
    }

    /// Movie content types for pickers, derived from the canonical
    /// movie extensions so the two can never drift.
    public static var movieContentTypes: [UTType] {
        SupportedMediaTypes.movieExtensions.compactMap { UTType(filenameExtension: $0) }
    }
}
