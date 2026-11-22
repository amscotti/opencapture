import AppKit
import Foundation
import OCCore
import OCHistory
import Observation

/// Browser type filter (HIST-03).
public enum HistoryFilterKind: String, Sendable, Hashable, Equatable, CaseIterable {
    case all
    case screenshots
    case scrolls
    case imports
    case projects
    case recordings
    case studios

    public func matches(_ entry: HistoryEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .screenshots:
            return entry.kind == .screenshot
        case .scrolls:
            return entry.kind == .scroll
        case .imports:
            return entry.kind == .importImage
        case .projects:
            return entry.kind == .project
        case .recordings:
            return entry.kind == .recording
        case .studios:
            return entry.kind == .studio
        }
    }
}

/// One date section in the browser grid.
public struct HistorySection: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let entries: [HistoryEntry]

    public init(id: String? = nil, title: String, entries: [HistoryEntry]) {
        self.id = id ?? title
        self.title = title
        self.entries = entries
    }
}

public enum HistorySections {
    private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [String: DateFormatter] = [:]

        func format(_ date: Date, calendar: Calendar) -> String {
            let key = "\(calendar.identifier)|\(calendar.timeZone.identifier)|\(calendar.locale?.identifier ?? "")"
            lock.lock()
            defer { lock.unlock() }
            let formatter: DateFormatter
            if let existing = formatters[key] {
                formatter = existing
            } else {
                let created = DateFormatter()
                created.calendar = calendar
                created.dateStyle = .long
                created.timeStyle = .none
                formatters[key] = created
                formatter = created
            }
            return formatter.string(from: date)
        }
    }

    private static let formatterCache = FormatterCache()

    /// Groups newest-first entries under Today / Yesterday / date
    /// titles. Pure over the injected calendar and clock for tests.
    /// Uses a cached formatter per calendar configuration.
    public static func group(
        _ entries: [HistoryEntry], calendar: Calendar = .current, now: Date = Date()
    ) -> [HistorySection] {
        group(
            entries, calendar: calendar, now: now,
            dateTitle: { formatterCache.format($0, calendar: calendar) })
    }

    static func group(
        _ entries: [HistoryEntry], calendar: Calendar, now: Date,
        dateTitle: (Date) -> String
    ) -> [HistorySection] {
        var sections: [HistorySection] = []
        var currentTitle: String?
        var current: [HistoryEntry] = []
        func flush() {
            if let title = currentTitle, !current.isEmpty {
                let sectionID = "\(sections.count)-\(title)"
                sections.append(HistorySection(id: sectionID, title: title, entries: current))
            }
            current = []
        }
        for entry in entries {
            let title = title(for: entry.capturedAt, calendar: calendar, now: now, dateTitle: dateTitle)
            if title != currentTitle {
                flush()
                currentTitle = title
            }
            current.append(entry)
        }
        flush()
        return sections
    }

    private static func title(
        for date: Date, calendar: Calendar, now: Date, dateTitle: (Date) -> String
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return HistoryStrings.today
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return HistoryStrings.yesterday
        }
        return dateTitle(date)
    }
}

/// Browser callbacks into the app. Thumbnails load per row on demand so
/// thousand-item histories never decode everything up front.
public struct HistoryBrowserActions: Sendable {
    public var reload: @Sendable () async -> [HistoryEntry]
    public var loadThumbnail: @Sendable (UUID) async -> NSImage?
    public var annotate: @Sendable (HistoryEntry) -> Void
    public var pin: @Sendable (HistoryEntry) -> Void
    public var copy: @Sendable (HistoryEntry) -> Void
    public var reveal: @Sendable (HistoryEntry) -> Void
    public var restore: @Sendable (HistoryEntry) -> Void
    public var ocr: @Sendable (HistoryEntry) -> Void
    public var rename: @Sendable (HistoryEntry, String) async -> Void
    public var deleteEntries: @Sendable ([HistoryEntry]) async -> Void
    public var clear: @Sendable () async -> Void
    public var openMovie: @Sendable (HistoryEntry) -> Void
    public var loadStorage: (@Sendable () async -> HistoryStorageReport)?

    public init(
        reload: @escaping @Sendable () async -> [HistoryEntry] = { [] },
        loadThumbnail: @escaping @Sendable (UUID) async -> NSImage? = { _ in nil },
        annotate: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        pin: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        copy: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        reveal: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        restore: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        ocr: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        rename: @escaping @Sendable (HistoryEntry, String) async -> Void = { _, _ in },
        deleteEntries: @escaping @Sendable ([HistoryEntry]) async -> Void = { _ in },
        clear: @escaping @Sendable () async -> Void = {},
        openMovie: @escaping @Sendable (HistoryEntry) -> Void = { _ in },
        loadStorage: (@Sendable () async -> HistoryStorageReport)? = nil
    ) {
        self.reload = reload
        self.loadThumbnail = loadThumbnail
        self.annotate = annotate
        self.pin = pin
        self.copy = copy
        self.reveal = reveal
        self.restore = restore
        self.ocr = ocr
        self.rename = rename
        self.deleteEntries = deleteEntries
        self.clear = clear
        self.openMovie = openMovie
        self.loadStorage = loadStorage
    }
}

/// History browser state (HIST-01…04): filter, multi-select, inline
/// rename, per-row thumbnails, and the retention footer inputs. The
/// model never touches the store or disk; actions inject everything.
@Observable
@MainActor
public final class HistoryBrowserModel {
    public var entries: [HistoryEntry] = []
    public var filter: HistoryFilterKind = .all {
        didSet { if filter != oldValue { updateFilteredSelection() } }
    }
    /// Searches local filenames, display names, and source-app metadata;
    /// captured-text/full-text search remains a distinct capability.
    public var searchText = "" {
        didSet { if searchText != oldValue { updateFilteredSelection() } }
    }
    public var selection: Set<UUID> = []
    private var selectionAnchor: UUID?
    public internal(set) var thumbnails: [UUID: NSImage] = [:]
    @ObservationIgnored var thumbnailAccessOrder: [UUID] = []
    @ObservationIgnored var thumbnailLoads: [UUID: Task<NSImage?, Never>] = [:]
    @ObservationIgnored var thumbnailGeneration = UUID()
    /// Upper bound on cached decoded thumbnails: a 5,000-entry library
    /// must not accumulate a decoded image per ever-visited row.
    public static let maxCachedThumbnails = 200
    public var renamingID: UUID?
    public var renameText = ""
    public var confirmClear = false
    /// Retention + storage inputs for the footer, mirrored from the app.
    public var retention: HistoryRetention = .oneWeek
    public var storage: HistoryStorageReport = HistoryStorageReport()

    public let actions: HistoryBrowserActions

    public init(actions: HistoryBrowserActions = HistoryBrowserActions()) {
        self.actions = actions
    }

    public var filteredEntries: [HistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            guard filter.matches(entry) else { return false }
            if query.isEmpty { return true }
            return [entry.displayName, entry.filename, entry.sourceApp ?? ""].contains {
                $0.localizedStandardContains(query)
            }
        }
    }

    public var sections: [HistorySection] {
        HistorySections.group(filteredEntries)
    }

    public var selectedEntries: [HistoryEntry] {
        entries.filter { selection.contains($0.id) }
    }

    /// Reloads entries from the store, refreshes storage accounting, and
    /// drops selection/rename state for entries that no longer exist.
    public func refresh() async {
        invalidateThumbnailLoads()
        let previousEntries = entries
        entries = await actions.reload()
        let ids = Set(entries.map { $0.id })
        selection.formIntersection(ids)
        if let renaming = renamingID, !ids.contains(renaming) {
            renamingID = nil
        }
        for id in thumbnails.keys where !ids.contains(id) {
            thumbnails[id] = nil
        }
        thumbnailAccessOrder.removeAll { !ids.contains($0) }
        updateFilteredSelection()
        if let loadStorage = actions.loadStorage {
            storage = await loadStorage()
        } else {
            let previousTotal = storage.totalBytes
            let removedBytes =
                previousEntries
                .filter { !ids.contains($0.id) }
                .reduce(0) { $0 + max($1.byteCount, 0) }
            let totalBytes: Int
            if entries.isEmpty {
                totalBytes = 0
            } else if previousTotal > 0 {
                totalBytes = max(0, previousTotal - removedBytes)
            } else {
                totalBytes = entries.reduce(0) { $0 + max($1.byteCount, 0) }
            }
            storage = HistoryStorageReport(
                itemCount: entries.count,
                totalBytes: totalBytes,
                oldestCapturedAt: entries.last?.capturedAt)
        }
    }

    public func clearThumbnailCache() {
        invalidateThumbnailLoads()
        thumbnails.removeAll()
        thumbnailAccessOrder.removeAll()
    }

    /// Click selection: plain click selects one, Command toggles,
    /// Shift extends from the anchor over the filtered order.
    public func select(id: UUID, commandHeld: Bool, shiftHeld: Bool) {
        if shiftHeld, let anchor = selectionAnchor, anchor != id {
            let order = filteredEntries.map { $0.id }
            guard let low = order.firstIndex(of: anchor), let high = order.firstIndex(of: id) else {
                selection = [id]
                return
            }
            selection = Set(order[min(low, high)...max(low, high)])
            return
        }
        if commandHeld {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
            selectionAnchor = id
            return
        }
        selection = [id]
        selectionAnchor = id
    }

    private func updateFilteredSelection() {
        let visible = Set(filteredEntries.map(\.id))
        selection.formIntersection(visible)
        if let anchor = selectionAnchor, !visible.contains(anchor) { selectionAnchor = nil }
    }

    public func beginRename(_ entry: HistoryEntry) {
        renamingID = entry.id
        renameText = entry.displayName
    }

    public func cancelRename() {
        renamingID = nil
        renameText = ""
    }

    public func commitRename() {
        guard let id = renamingID,
            let entry = entries.first(where: { $0.id == id })
        else {
            renamingID = nil
            return
        }
        renamingID = nil
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entry.displayName else {
            return
        }
        Task {
            await actions.rename(entry, trimmed)
            await refresh()
        }
    }

    public func entry(id: UUID) -> HistoryEntry? {
        entries.first { $0.id == id }
    }

    /// The cell's primary gesture (double-click, Return, first
    /// VoiceOver action): recordings open in the player, everything
    /// else annotates/opens in the editor.
    public func primaryAction(for entry: HistoryEntry) {
        if entry.kind == .recording {
            actions.openMovie(entry)
        } else {
            actions.annotate(entry)
        }
    }

    /// Neighbor in filtered order for arrow-key navigation. Returns
    /// nil when `id` is unknown or the step leaves the list.
    public func neighborID(of id: UUID, offsetBy delta: Int) -> UUID? {
        let order = filteredEntries.map { $0.id }
        guard let index = order.firstIndex(of: id) else {
            return nil
        }
        let next = index + delta
        guard order.indices.contains(next) else {
            return nil
        }
        return order[next]
    }
}
