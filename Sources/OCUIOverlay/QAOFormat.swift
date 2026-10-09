import Foundation

/// Measured-size formatting for the info line. Catalog defaults are
/// injectable for tests whose package catalogs are not compiled.
public enum QAOModelFormat {
    public static func size(
        _ bytes: Int,
        bytesFormat: String = OCOverlayStrings.sizeBytes,
        kbFormat: String = OCOverlayStrings.sizeKB,
        mbFormat: String = OCOverlayStrings.sizeMB
    ) -> String {
        if bytes < 1024 {
            return String(format: bytesFormat, String(bytes))
        }
        if bytes < 1024 * 1024 {
            return String(format: kbFormat, String(format: "%.1f", Double(bytes) / 1024))
        }
        return String(format: mbFormat, String(format: "%.1f", Double(bytes) / (1024 * 1024)))
    }

    /// Formats a movie duration as `M:SS` or `H:MM:SS`.
    public static func duration(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
