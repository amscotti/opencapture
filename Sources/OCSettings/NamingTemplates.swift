import Foundation

/// Values available to a naming template (WF-06).
public struct NamingContext: Sendable, Equatable {
    public var date: Date
    public var counter: Int
    public var appName: String
    public var windowTitle: String
    public var customText: String

    public init(
        date: Date = Date(), counter: Int = 1, appName: String = "", windowTitle: String = "", customText: String = ""
    ) {
        self.date = date
        self.counter = counter
        self.appName = appName
        self.windowTitle = windowTitle
        self.customText = customText
    }
}

/// One template engine for capture filenames, the ask-for-name dialog,
/// and export destinations. Tokens are `{name}`; unknown tokens are
/// left literal so a typo stays visible instead of silently vanishing.
public enum NamingTemplates {
    public static let defaultTemplate = "Screenshot {date} {time}"

    /// Supported tokens and their meaning, for settings UI and docs.
    public static let supportedTokens: [(token: String, meaning: String)] = [
        ("date", "Capture date (YYYY-MM-DD)"),
        ("time", "Capture time, 24h (HH-MM-SS)"),
        ("time12", "Capture time, 12h (HH-MM-SS-AMPM)"),
        ("timeUTC", "Capture time in UTC (HH-MM-SSZ)"),
        ("month", "Capture month (MM)"),
        ("counter", "Auto-incrementing counter"),
        ("app", "Front app name"),
        ("window", "Window title"),
        ("text", "Custom text from settings"),
    ]

    public static func render(_ template: String, context: NamingContext, calendar: Calendar = .current) -> String {
        var output = template
        let values = valuesByToken(context: context, calendar: calendar)
        for (token, value) in values {
            output = output.replacingOccurrences(of: "{\(token)}", with: value)
        }
        return output
    }

    /// Sanitizes one filename component so template values cannot
    /// escape the destination: path separators, colons, and control
    /// characters become dashes; leading/trailing dots and whitespace
    /// are trimmed; an empty result falls back to "Untitled".
    public static func sanitize(_ component: String) -> String {
        var cleaned = component
        let illegal = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        cleaned = cleaned.components(separatedBy: illegal).joined(separator: "-")
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". \t"))
        if cleaned.isEmpty {
            return "Untitled"
        }
        return String(cleaned.prefix(200))
    }

    private static func valuesByToken(context: NamingContext, calendar: Calendar) -> [(String, String)] {
        let date = context.date
        var utcCalendar = calendar
        utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return [
            ("date", format(date, calendar: calendar, template: "yyyy-MM-dd")),
            ("time", format(date, calendar: calendar, template: "HH-mm-ss")),
            ("time12", format(date, calendar: calendar, template: "hh-mm-ss-a")),
            ("timeUTC", format(date, calendar: utcCalendar, template: "HH-mm-ss") + "Z"),
            ("month", format(date, calendar: calendar, template: "MM")),
            ("counter", String(context.counter)),
            ("app", sanitize(context.appName)),
            ("window", sanitize(context.windowTitle)),
            ("text", sanitize(context.customText)),
        ]
    }

    private static func format(_ date: Date, calendar: Calendar, template: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        // The formatter's own time zone wins over the calendar's; without
        // this line UTC tokens render in local time.
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = template
        return formatter.string(from: date)
    }
}
