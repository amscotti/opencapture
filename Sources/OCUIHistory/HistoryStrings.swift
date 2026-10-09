import Foundation

/// Bundle anchor for the history catalog.
public enum OCUIHistoryBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized history-browser strings. Resolved from this module's
/// String Catalog; the key itself is the fallback.
public enum HistoryStrings {
    public static func text(_ key: String) -> String {
        let resolved = OCUIHistoryBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
        return resolved.isEmpty ? key : resolved
    }

    public static var title: String { text("history.title") }
    public static var searchPrompt: String { text("history.search.prompt") }
    public static var noMatchesTitle: String { text("history.search.emptyTitle") }
    public static var noMatchesMessage: String { text("history.search.emptyMessage") }
    public static var filter: String { text("history.filter") }
    public static var filterAll: String { text("history.filter.all") }
    public static var filterScreenshots: String { text("history.filter.screenshots") }
    public static var filterScrolls: String { text("history.filter.scrolls") }
    public static var filterImports: String { text("history.filter.imports") }
    public static var filterProjects: String { text("history.filter.projects") }
    public static var filterRecordings: String { text("history.filter.recordings") }
    public static var filterStudios: String { text("history.filter.studios") }
    public static var play: String { text("history.action.play") }
    public static var clear: String { text("history.clear") }
    public static var clearConfirmTitle: String { text("history.clear.confirmTitle") }
    public static var clearConfirmMessage: String { text("history.clear.confirmMessage") }
    public static var clearConfirmAction: String { text("history.clear.confirmAction") }
    public static var cancel: String { text("history.cancel") }
    public static var emptyTitle: String { text("history.empty.title") }
    public static var emptyMessage: String { text("history.empty.message") }
    public static var today: String { text("history.today") }
    public static var yesterday: String { text("history.yesterday") }
    public static var open: String { text("history.action.open") }
    public static var annotate: String { text("history.action.annotate") }
    public static var copy: String { text("history.action.copy") }
    public static var pin: String { text("history.action.pin") }
    public static var restore: String { text("history.action.restore") }
    public static var reveal: String { text("history.action.reveal") }
    public static var ocr: String { text("history.action.ocr") }
    public static var rename: String { text("history.action.rename") }
    public static var delete: String { text("history.action.delete") }
    public static var retentionDay: String { text("history.retention.day") }
    public static var retentionWeek: String { text("history.retention.week") }
    public static var retentionMonth: String { text("history.retention.month") }
    public static var retentionFooter: String { text("history.footer.retention") }
    public static var retentionOff: String { text("history.footer.off") }
    public static var itemsCount: String { text("history.footer.items") }
}

extension HistoryStrings {
    /// Every key the UI resolves. Tests assert each exists in the catalog
    /// with no orphans.
    public static var allKeys: [String] {
        [
            "history.title", "history.search.prompt", "history.search.emptyTitle", "history.search.emptyMessage",
            "history.filter", "history.filter.all", "history.filter.screenshots",
            "history.filter.scrolls", "history.filter.imports", "history.filter.projects",
            "history.filter.recordings", "history.filter.studios", "history.action.play",
            "history.clear", "history.clear.confirmTitle", "history.clear.confirmMessage",
            "history.clear.confirmAction", "history.cancel", "history.empty.title",
            "history.empty.message", "history.today", "history.yesterday",
            "history.action.open", "history.action.annotate", "history.action.copy",
            "history.action.pin", "history.action.restore", "history.action.reveal",
            "history.action.ocr", "history.action.rename", "history.action.delete",
            "history.retention.day", "history.retention.week", "history.retention.month",
            "history.footer.retention", "history.footer.off", "history.footer.items",
        ]
    }
}
