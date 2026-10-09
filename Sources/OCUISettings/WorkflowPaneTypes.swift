import Foundation

/// History storage summary for the History pane footer. Plain data:
/// the settings UI never imports the history engine.
public struct HistoryPaneStats: Sendable, Equatable {
    public let itemCount: Int
    public let totalBytes: Int

    public init(itemCount: Int = 0, totalBytes: Int = 0) {
        self.itemCount = itemCount
        self.totalBytes = totalBytes
    }
}

/// What clearing app-managed captured data removed, per store.
public struct ClearManagedDataReport: Sendable, Equatable {
    public let historyRemoved: Int
    public let pinsRemoved: Int
    public let tempRemoved: Int
    public let logsRemoved: Int

    public init(historyRemoved: Int = 0, pinsRemoved: Int = 0, tempRemoved: Int = 0, logsRemoved: Int = 0) {
        self.historyRemoved = historyRemoved
        self.pinsRemoved = pinsRemoved
        self.tempRemoved = tempRemoved
        self.logsRemoved = logsRemoved
    }

    public var totalRemoved: Int {
        historyRemoved + pinsRemoved + tempRemoved + logsRemoved
    }
}

/// History/Advanced pane callbacks into the app. The settings UI never
/// imports the history or pin engines; the app injects these closures.
public struct WorkflowPaneActions: Sendable {
    public var loadHistoryStats: @Sendable () async -> HistoryPaneStats
    public var openHistory: @Sendable () -> Void
    public var clearHistory: @Sendable () async -> Void
    public var clearManagedData: @Sendable () async -> ClearManagedDataReport

    public init(
        loadHistoryStats: @escaping @Sendable () async -> HistoryPaneStats = { HistoryPaneStats() },
        openHistory: @escaping @Sendable () -> Void = {},
        clearHistory: @escaping @Sendable () async -> Void = {},
        clearManagedData: @escaping @Sendable () async -> ClearManagedDataReport = { ClearManagedDataReport() }
    ) {
        self.loadHistoryStats = loadHistoryStats
        self.openHistory = openHistory
        self.clearHistory = clearHistory
        self.clearManagedData = clearManagedData
    }
}
