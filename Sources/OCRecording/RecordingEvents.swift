import Foundation
import OCCore

/// Versioned event journal schema (ADR-0009 §events): cursor samples,
/// clicks, keystrokes, camera edit decisions, and mic-mute spans —
/// all in output seconds on the shared timebase. The journal carries
/// display labels and geometry only: no raw event payloads, no
/// keystroke characters beyond their display label, and logs never
/// contain journal contents.
public enum JournalEventKind: String, Sendable, Hashable, Equatable, Codable {
    case cursor
    case click
    case key
    case camera
    case micMute
}

/// One journal entry. `outputTime` is seconds on the pause-mapped
/// output timeline; coordinates are output pixels.
public struct JournalEvent: Sendable, Hashable, Equatable, Codable {
    public var kind: JournalEventKind
    public var outputTime: Double
    // x/y are the journal and Core Graphics vocabulary; renaming the
    // stored properties would churn the persisted contract for no gain.
    /// Cursor/click position in output pixels (top-left origin).
    public var x: Double?  // swiftlint:disable:this identifier_name
    public var y: Double?  // swiftlint:disable:this identifier_name
    /// Cursor visibility at this sample.
    public var cursorVisible: Bool?
    /// Cursor appearance asset ID (`stock-arrow` until appearance
    /// capture is proven; see the S1 gap note).
    public var appearanceID: String?
    /// Cursor hotspot offset in appearance pixels.
    public var hotspotX: Double?
    public var hotspotY: Double?
    /// Click button (1 = primary) and click count.
    public var button: Int?
    public var clickCount: Int?
    /// Keystroke display label (for example "⌘", "⌫", "A") plus
    /// whether it came from the modifiers/shortcuts filter.
    public var keyLabel: String?
    public var keyIsShortcut: Bool?
    /// Camera decision payload (see `CameraEditDecision`).
    public var camera: CameraEditDecision?
    /// Mic-mute span end in output seconds (start is `outputTime`).
    public var muteEnd: Double?

    public init(
        kind: JournalEventKind,
        outputTime: Double,
        x: Double? = nil,  // swiftlint:disable:this identifier_name
        y: Double? = nil,  // swiftlint:disable:this identifier_name
        cursorVisible: Bool? = nil,
        appearanceID: String? = nil,
        hotspotX: Double? = nil,
        hotspotY: Double? = nil,
        button: Int? = nil,
        clickCount: Int? = nil,
        keyLabel: String? = nil,
        keyIsShortcut: Bool? = nil,
        camera: CameraEditDecision? = nil,
        muteEnd: Double? = nil
    ) {
        self.kind = kind
        self.outputTime = outputTime
        self.x = x
        self.y = y
        self.cursorVisible = cursorVisible
        self.appearanceID = appearanceID
        self.hotspotX = hotspotX
        self.hotspotY = hotspotY
        self.button = button
        self.clickCount = clickCount
        self.keyLabel = keyLabel
        self.keyIsShortcut = keyIsShortcut
        self.camera = camera
        self.muteEnd = muteEnd
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(JournalEventKind.self, forKey: .kind)
        outputTime = try container.decodeIfPresent(Double.self, forKey: .outputTime) ?? 0
        x = try container.decodeIfPresent(Double.self, forKey: .x)
        y = try container.decodeIfPresent(Double.self, forKey: .y)
        cursorVisible = try container.decodeIfPresent(Bool.self, forKey: .cursorVisible)
        appearanceID = try container.decodeIfPresent(String.self, forKey: .appearanceID)
        hotspotX = try container.decodeIfPresent(Double.self, forKey: .hotspotX)
        hotspotY = try container.decodeIfPresent(Double.self, forKey: .hotspotY)
        button = try container.decodeIfPresent(Int.self, forKey: .button)
        clickCount = try container.decodeIfPresent(Int.self, forKey: .clickCount)
        keyLabel = try container.decodeIfPresent(String.self, forKey: .keyLabel)
        keyIsShortcut = try container.decodeIfPresent(Bool.self, forKey: .keyIsShortcut)
        camera = try container.decodeIfPresent(CameraEditDecision.self, forKey: .camera)
        muteEnd = try container.decodeIfPresent(Double.self, forKey: .muteEnd)
    }
}

/// The staged journal document (`events.json`, version 1).
public struct EventJournalDocument: Sendable, Equatable, Codable {
    public static let currentVersion = 1

    public var version: Int
    public var events: [JournalEvent]

    public init(version: Int = currentVersion, events: [JournalEvent] = []) {
        self.version = version
        self.events = events
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        events = try container.decodeIfPresent([JournalEvent].self, forKey: .events) ?? []
    }
}

/// In-memory journal accumulator. Events append during active
/// recording only; when memory exceeds the limit, the oldest half
/// spills to the staged file so nothing is silently dropped.
public struct EventJournal: Sendable {
    public private(set) var events: [JournalEvent]
    public private(set) var spilledCount: Int
    private var memoryLimit: Int

    public init(memoryLimit: Int = RecordingLimits().maxJournalEventsInMemory) {
        self.events = []
        self.spilledCount = 0
        self.memoryLimit = memoryLimit
    }

    /// Rebuilds the queryable journal from a stored document (export
    /// path). Events keep document order (output-time ascending).
    public init(document: EventJournalDocument) {
        self.events = document.events
        self.spilledCount = 0
        self.memoryLimit = max(document.events.count, 1)
    }

    /// Appends one event. Returns the spilled batch when memory
    /// exceeded the limit (the service persists it immediately).
    public mutating func append(_ event: JournalEvent) -> [JournalEvent]? {
        events.append(event)
        guard events.count > memoryLimit else {
            return nil
        }
        let count = events.count / 2
        let spilled = Array(events.prefix(count))
        events.removeFirst(count)
        spilledCount += spilled.count
        return spilled
    }

    /// Cursor sample at or before `outputTime` (for compositing).
    public func cursor(at outputTime: Double) -> JournalEvent? {
        events.last { $0.kind == .cursor && $0.outputTime <= outputTime }
    }

    /// Clicks within `[outputTime - window, outputTime]` (for the
    /// click animation window).
    public func clicks(before outputTime: Double, window: Double) -> [JournalEvent] {
        events.filter { $0.kind == .click && $0.outputTime <= outputTime && $0.outputTime > outputTime - window }
    }

    /// Key events within `[outputTime - window, outputTime]` (for
    /// the on-screen key caption, including shortcut filtering).
    public func keyEvents(before outputTime: Double, window: Double) -> [JournalEvent] {
        events.filter { event in
            event.kind == .key && event.outputTime <= outputTime && event.outputTime > outputTime - window
        }
    }

    /// Key labels within `[outputTime - window, outputTime]` (for the
    /// on-screen key caption).
    public func keys(before outputTime: Double, window: Double) -> [String] {
        events.compactMap { event in
            guard event.kind == .key, event.outputTime <= outputTime,
                event.outputTime > outputTime - window
            else {
                return nil
            }
            return event.keyLabel
        }
    }

    /// True when `outputTime` falls inside a mic-mute span.
    public func isMicMuted(at outputTime: Double) -> Bool {
        events.contains {
            $0.kind == .micMute && outputTime >= $0.outputTime
                && outputTime < ($0.muteEnd ?? $0.outputTime)
        }
    }

    /// Latest camera decision at or before `outputTime`.
    public func camera(at outputTime: Double) -> CameraEditDecision? {
        events.last { $0.kind == .camera && $0.outputTime <= outputTime }?.camera
    }
}
