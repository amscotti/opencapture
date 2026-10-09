import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCExport
import Observation

/// Movie payload for a Quick Access card. Image cards leave this
/// nil; movie cards set it and use `fullImage`/`prepared` for the
/// poster frame only (never for byte-accurate movie operations —
/// those go through `savedURL` and the history store).
public struct QAOMovie: Sendable, Hashable, Equatable {
    public var durationSeconds: Double
    public var audioSummary: String?
    /// Retained source bundle for Studio editing (nil for trims and
    /// imports, which open as flat projects).
    public var bundleURL: URL?
    /// Finalized, app-managed movie retained independently of its staged
    /// save lease. Never set to a user-owned import/export. Released with
    /// the card; preserves a completed recording when staging/save fails.
    public var transientFileURL: URL?

    public init(
        durationSeconds: Double, audioSummary: String? = nil, bundleURL: URL? = nil, transientFileURL: URL? = nil
    ) {
        self.durationSeconds = durationSeconds
        self.audioSummary = audioSummary
        self.bundleURL = bundleURL
        self.transientFileURL = transientFileURL
    }
}

/// One Quick Access card's content. MainActor-confined through the model.
public struct QAOItem: Identifiable, Equatable {
    public let id: UUID
    public var kind: CaptureKind
    public var thumbnail: NSImage
    /// Retained full-resolution source (transient lease, independent of
    /// persistent history).
    public internal(set) var fullImage: CGImage?
    public var pixelSize: CGSize
    /// Measured encoded size in bytes (never an estimate).
    public var byteCount: Int
    public var filename: String
    public var prepared: PreparedImage
    public var savedURL: URL?
    public var autoSaved: Bool
    public var scale: OCScale
    public var createdAt: Date
    public var movie: QAOMovie?

    public init(
        id: UUID = UUID(), kind: CaptureKind, thumbnail: NSImage, fullImage: CGImage,
        pixelSize: CGSize, byteCount: Int, filename: String, prepared: PreparedImage,
        savedURL: URL? = nil, autoSaved: Bool = false, scale: OCScale, createdAt: Date = Date(),
        movie: QAOMovie? = nil
    ) {
        self.id = id
        self.kind = kind
        self.thumbnail = thumbnail
        self.fullImage = fullImage
        self.pixelSize = pixelSize
        self.byteCount = byteCount
        self.filename = filename
        self.prepared = prepared
        self.savedURL = savedURL
        self.autoSaved = autoSaved
        self.scale = scale
        self.createdAt = createdAt
        self.movie = movie
    }

    /// True for movie cards (image-only actions stay hidden).
    public var isMovie: Bool {
        movie != nil
    }

    /// Actual retained raster storage plus encoded bytes. Display metadata
    /// can differ from a movie poster or a transformed image (QAO-01/06).
    public var retainedByteCost: Int {
        let decoded = (fullImage?.bytesPerRow ?? 0).multipliedReportingOverflow(by: fullImage?.height ?? 0)
        guard !decoded.overflow else { return .max }
        let total = decoded.partialValue.addingReportingOverflow(prepared.encoded.data.count)
        return total.overflow ? .max : total.partialValue
    }

    /// Reconstructs an evicted raster from this card's flattened encoding.
    /// Memory pressure never substitutes a pristine source or discards an
    /// unsaved capture merely to free its decoded bitmap (QAO-02/07).
    public func resolvedImage() throws -> CGImage {
        if let fullImage { return fullImage }
        let image = isMovie ? thumbnail : NSImage(data: prepared.encoded.data)
        guard let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw OCError(code: .outputFailed, recovery: .retry, details: ["reason": "capture-undecodable"])
        }
        return pixels
    }

    public static func == (lhs: QAOItem, rhs: QAOItem) -> Bool {
        lhs.id == rhs.id
    }
}

/// Card actions. Only implemented actions exist.
public enum QAOAction: Sendable, Equatable {
    case copyImage
    case copyFile
    case save
    case saveAs
    case saveAll
    case trash
    case reveal
    case rename
    case scale1x
    case preview
    case close
    case closeAll
    case annotate
    case rotateLeft
    case rotateRight
    case flipHorizontal
    case flipVertical
    case pin
    case share
    case print
    case playMovie
    case trim
    case openInStudio
    case ocr
}

/// Quick Access stack (QAO-01..10): newest-first cards, auto-close
/// with hover/focus/drag pause, restore-last-closed, hide-all, and bounded
/// transient leases. Actions dispatch to the session through `onAction`;
/// the model never touches the clipboard, disk, or pasteboard itself.
@Observable
@MainActor
public final class QAOModel {
    public static let maxVisible = 3
    public static let maxRetained = 20
    /// Decoded-cache budget, including restore-last-closed. Encoded captures
    /// remain retained for output even when they alone exceed the budget.
    public static let maxRetainedDecodedBytes = 512 * 1024 * 1024
    private let retainedByteLimit: Int

    public private(set) var items: [QAOItem] = []
    public private(set) var lastClosed: QAOItem?
    public var hovering: Set<UUID> = []
    public var expandedOverflow = false
    public var focusedItemID: UUID?
    /// True while the card panel is key: auto-close pauses for every card.
    public var panelKey = false
    public var autoCloseSeconds: Double? {
        didSet {
            guard autoCloseSeconds != oldValue else {
                return
            }
            let now = Date()
            deadlines = [:]
            if let seconds = autoCloseSeconds {
                for item in items {
                    deadlines[item.id] = now.addingTimeInterval(seconds)
                }
            }
            lastExpirationCheck = now
            restartTickerIfNeeded()
        }
    }
    /// True while every overlay is temporarily hidden (QAO-09). Cards
    /// keep their auto-close deadlines while hidden; un-hiding shows
    /// whatever remains.
    public var overlaysHidden = false

    public var onAction: ((QAOAction, QAOItem?) -> Void)?
    public var onRelease: ((QAOItem) -> Void)?
    /// The host presents typed preparation failures without losing the card.
    public var onError: ((OCError) -> Void)?

    var deadlines: [UUID: Date] = [:]
    @ObservationIgnored var ticker: Task<Void, Never>?
    var lastExpirationCheck = Date()
    var activeDrags: [UUID: UUID] = [:]
    @ObservationIgnored var dragTransfers: [UUID: UUID] = [:]
    @ObservationIgnored var deferredDragCleanup: [UUID: [() -> Void]] = [:]

    public init(retainedByteLimit: Int = QAOModel.maxRetainedDecodedBytes) {
        self.retainedByteLimit = max(retainedByteLimit, 1)
    }

    public var visibleItems: [QAOItem] {
        Array(items.prefix(Self.maxVisible))
    }

    public var overflowItems: [QAOItem] {
        Array(items.dropFirst(Self.maxVisible))
    }

    // MARK: - Stack

    public func insert(_ item: QAOItem) {
        expandedOverflow = false
        items.insert(item, at: 0)
        focusedItemID = item.id
        if let seconds = autoCloseSeconds {
            deadlines[item.id] = Date().addingTimeInterval(seconds)
        }
        while items.count > Self.maxRetained {
            if let dropped = items.popLast() {
                release(dropped)
            }
        }
        evictOverPixelBudget(preserving: item.id)
        ensureTicker()
    }

    /// Bound real allocations instead of multiplying advisory dimensions.
    private func evictOverPixelBudget(preserving id: UUID? = nil) {
        if retainedByteCost > retainedByteLimit {
            lastClosed?.fullImage = nil
        }
        let preserved = id ?? items.first?.id
        for index in items.indices.reversed() where items[index].id != preserved {
            guard retainedByteCost > retainedByteLimit else { break }
            items[index].fullImage = nil
        }
    }

    public var retainedByteCost: Int {
        let retained = items + (lastClosed.map { [$0] } ?? [])
        return retained.reduce(0) { total, item in
            let next = total.addingReportingOverflow(item.retainedByteCost)
            return next.overflow ? .max : next.partialValue
        }
    }

    public func close(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        let removed = items.remove(at: index)
        deadlines[id] = nil
        hovering.remove(id)
        // Retain the last closed item for mis-click recovery; the
        // previously retained one is released.
        if let previous = lastClosed {
            release(previous)
        }
        lastClosed = removed
        evictOverPixelBudget()
        if focusedItemID == id {
            focusedItemID = items.first?.id
        }
        stopTickerIfEmpty()
    }

    public func closeAll() {
        // Only the newest survives as the restorable item; the rest are
        // released immediately.
        if let newest = items.first {
            for item in items.dropFirst() {
                release(item)
            }
            if let previous = lastClosed {
                release(previous)
            }
            lastClosed = newest
        }
        items = []
        deadlines = [:]
        hovering = []
        focusedItemID = nil
        stopTickerIfEmpty()
    }

    public func restoreLastClosed() {
        guard let item = lastClosed else {
            return
        }
        lastClosed = nil
        insert(item)
    }

    // MARK: - Updates from action handlers

    public func markSaved(id: UUID, url: URL, auto: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        items[index].savedURL = url
        items[index].autoSaved = auto
        if items[index].movie?.transientFileURL == url {
            items[index].movie?.transientFileURL = nil
        }
    }

    public func applyRename(id: UUID, filename: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        items[index].filename = filename
    }

    public func replaceImage(id: UUID, fullImage: CGImage, thumbnail: NSImage, prepared: PreparedImage, scale: OCScale)
    {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        items[index].fullImage = fullImage
        items[index].thumbnail = thumbnail
        items[index].prepared = prepared
        items[index].pixelSize = CGSize(width: prepared.encoded.pixelWidth, height: prepared.encoded.pixelHeight)
        items[index].byteCount = prepared.encoded.byteCount
        items[index].scale = scale
        // The previous user-owned export describes another revision.
        // Keep it intact, but never hand it out as the edited card.
        items[index].savedURL = nil
        items[index].autoSaved = false
        evictOverPixelBudget(preserving: id)
    }

    public func item(id: UUID) -> QAOItem? {
        items.first { $0.id == id }
    }

    // MARK: - Keyboard

    /// Tabs/arrows cycle focus among all retained cards (visible and
    /// overflow), so no unsaved item is keyboard-unreachable.
    public func cycleFocus(forward: Bool) {
        guard !items.isEmpty else {
            return
        }
        let ids = items.map { $0.id }
        guard let current = focusedItemID, let index = ids.firstIndex(of: current) else {
            focusedItemID = ids.first
            return
        }
        let next = forward ? (index + 1) % ids.count : (index + ids.count - 1) % ids.count
        focusedItemID = ids[next]
        if next >= Self.maxVisible {
            expandedOverflow = true
        }
    }

    func release(_ item: QAOItem) {
        deadlines[item.id] = nil
        let callback = onRelease
        var released = item
        released.fullImage = nil
        afterDragTransfers(for: item.id) { callback?(released) }
    }
}
