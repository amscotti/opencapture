import Foundation

/// History retention policy (HIST-06). Shared vocabulary: the settings
/// schema stores it and the history store interprets it. `off` stops
/// new entries; existing entries keep the expiry they recorded.
/// Durations resolve on a UTC calendar so daylight-saving transitions
/// never shift expiry. Display names live in UI catalogs, not here.
public enum HistoryRetention: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case oneDay
    case oneWeek
    case oneMonth
    case off

    /// UTC calendar shared by expiry computation and tests.
    public static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Expiry for an entry captured at `date`. Nil for `off` (which the
    /// store refuses to record) and for callers that keep no expiry.
    public func expiresAt(capturedAt date: Date) -> Date? {
        let calendar = Self.utcCalendar
        switch self {
        case .oneDay:
            return calendar.date(byAdding: .day, value: 1, to: date)
        case .oneWeek:
            return calendar.date(byAdding: .day, value: 7, to: date)
        case .oneMonth:
            return calendar.date(byAdding: .month, value: 1, to: date)
        case .off:
            return nil
        }
    }
}
