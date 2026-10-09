import Foundation
import OCCore
import OCSettings

/// Save-destination resolution (IO-03): default folder, per-type
/// subfolders, sanitized unique filenames, and the Retina `@2x` suffix.
/// Every generated component is sanitized so template values cannot
/// escape the destination.
public enum ExportDestination {
    /// Resolves the save folder: the configured path when set, else the
    /// user's Desktop.
    public static func saveFolder(configuredPath: String?) -> URL {
        if let configuredPath, !configuredPath.isEmpty {
            return URL(fileURLWithPath: configuredPath, isDirectory: true)
        }
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        return desktop ?? FileManager.default.temporaryDirectory
    }

    /// Subfolder for one capture kind when organization is enabled.
    public static func subfolder(kind: CaptureKind, enabled: Bool) -> String? {
        guard enabled else {
            return nil
        }
        switch kind {
        case .area: return "Areas"
        case .window: return "Windows"
        case .display: return "Displays"
        case .scroll: return "Scrolling"
        case .record: return "Recordings"
        }
    }

    /// Builds the final filename (without validation of the template
    /// itself): sanitized stem, optional `@2x` suffix, format extension.
    public static func filename(stem: String, format: ExportImageFormat, retinaSuffix: Bool) -> String {
        let clean = NamingTemplates.sanitize(stem)
        let suffixed = retinaSuffix ? clean + "@2x" : clean
        return suffixed + "." + format.fileExtension
    }

    /// Returns a non-colliding destination URL, appending " 2", " 3",
    /// … when needed. The check-then-create race is closed by the
    /// FileStore's atomic commit, which owns the final write.
    public static func uniqueURL(in folder: URL, filename: String) -> URL {
        let candidate = folder.appendingPathComponent(filename, isDirectory: false)
        if !FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = (filename as NSString).deletingPathExtension
        let suffix = (filename as NSString).pathExtension
        var index = 2
        while true {
            let next = folder.appendingPathComponent("\(stem) \(index).\(suffix)", isDirectory: false)
            if !FileManager.default.fileExists(atPath: next.path) {
                return next
            }
            index += 1
        }
    }
}
