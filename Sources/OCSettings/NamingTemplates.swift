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
        let values = valuesByToken(template: template, context: context, calendar: calendar)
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

    private static func valuesByToken(
        template: String, context: NamingContext, calendar: Calendar
    ) -> [(String, String)] {
        let date = context.date
        let local = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = local.year ?? 0
        let month = local.month ?? 0
        let day = local.day ?? 0
        let hour = local.hour ?? 0
        let minute = local.minute ?? 0
        let second = local.second ?? 0
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        let period = hour < 12 ? "AM" : "PM"
        var values: [(String, String)] = [
            ("date", "\(fourDigits(year))-\(twoDigits(month))-\(twoDigits(day))"),
            ("time", "\(twoDigits(hour))-\(twoDigits(minute))-\(twoDigits(second))"),
            ("time12", "\(twoDigits(hour12))-\(twoDigits(minute))-\(twoDigits(second))-\(period)"),
            ("month", twoDigits(month)),
            ("counter", String(context.counter)),
            ("app", sanitize(context.appName)),
            ("window", sanitize(context.windowTitle)),
            ("text", sanitize(context.customText)),
        ]
        if template.contains("{timeUTC}") {
            var utcCalendar = calendar
            utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
            let utc = utcCalendar.dateComponents([.hour, .minute, .second], from: date)
            let utcTime =
                "\(twoDigits(utc.hour ?? 0))-\(twoDigits(utc.minute ?? 0))-\(twoDigits(utc.second ?? 0))Z"
            values.append(("timeUTC", utcTime))
        }
        return values
    }

    private static func twoDigits(_ value: Int) -> String {
        let clamped = max(0, value)
        return clamped < 10 ? "0\(clamped)" : String(clamped)
    }

    private static func fourDigits(_ value: Int) -> String {
        let clamped = max(0, value)
        if clamped < 10 { return "000\(clamped)" }
        if clamped < 100 { return "00\(clamped)" }
        if clamped < 1000 { return "0\(clamped)" }
        return String(clamped)
    }
}
