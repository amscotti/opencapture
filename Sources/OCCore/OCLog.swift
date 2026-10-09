import OSLog

/// Logging facade. Categories are fixed; captured payloads, recognized text,
/// file contents, and keystrokes must never be logged. Identifiers and
/// timings are safe. Use ``redact(_:keeping:)`` for values of unknown safety.
public enum OCLog {
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let recording = Logger(subsystem: subsystem, category: "recording")
    public static let userInterface = Logger(subsystem: subsystem, category: "ui")

    public static let subsystem = "com.opencapture"

    /// Masks a value for logs, keeping a short recognizable prefix.
    ///
    /// Returns `"<empty>"` for empty input and `"<redacted>"` when `keeping`
    /// is zero, so call sites cannot accidentally emit raw values.
    public static func redact(_ value: String, keeping prefixCount: Int = 4) -> String {
        if value.isEmpty {
            return "<empty>"
        }
        if prefixCount <= 0 {
            return "<redacted>"
        }
        if value.count <= prefixCount {
            return value
        }
        return value.prefix(prefixCount) + "…"
    }
}
