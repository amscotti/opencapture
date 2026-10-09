import Foundation
import OCCore

/// One persisted pin: an independently retained image asset plus view
/// state. Assets live under `Pins/assets/` and survive history pruning,
/// history deletion, and restart; only pin deletion removes them.
public struct PinRecord: Sendable, Hashable, Equatable, Codable {
    public var id: UUID
    public var displayName: String
    /// PNG filename under `assets/`.
    public var assetFilename: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// View frame in screen points (origin bottom-left, Cocoa space).
    public var frame: StoredRect
    /// View opacity 0.2–1.0. Never alters the asset pixels.
    public var opacity: Double
    /// Click-through lock. Restored as-is; never silently unlocked.
    public var locked: Bool
    public var hidden: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        displayName: String,
        assetFilename: String,
        pixelWidth: Int,
        pixelHeight: Int,
        frame: StoredRect,
        opacity: Double = 1,
        locked: Bool = false,
        hidden: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.assetFilename = assetFilename
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frame = frame
        self.opacity = opacity
        self.locked = locked
        self.hidden = hidden
        self.createdAt = createdAt
    }
}

/// Codable rectangle in Cocoa screen points.
public struct StoredRect: Sendable, Hashable, Equatable, Codable {
    public var minX: Double
    public var minY: Double
    public var width: Double
    public var height: Double

    public init(minX: Double, minY: Double, width: Double, height: Double) {
        self.minX = minX
        self.minY = minY
        self.width = width
        self.height = height
    }
}

/// Pin appearance preferences (PIN-07): hairline border, drop shadow,
/// and content corner radius. View styling only — never touches pixels.
public struct PinAppearancePrefs: Sendable, Hashable, Equatable, Codable {
    public var showsBorder: Bool
    public var showsShadow: Bool
    public var cornerRadius: Double

    public init(showsBorder: Bool = true, showsShadow: Bool = true, cornerRadius: Double = 10) {
        self.showsBorder = showsBorder
        self.showsShadow = showsShadow
        self.cornerRadius = cornerRadius
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showsBorder = try container.decodeIfPresent(Bool.self, forKey: .showsBorder) ?? true
        showsShadow = try container.decodeIfPresent(Bool.self, forKey: .showsShadow) ?? true
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 10
    }
}

private struct PinStateFile: Codable {
    var version: Int
    var pins: [PinRecord]
}

/// Durable pin storage (PIN-05): `Pins/state.json` plus independently
/// retained assets under `Pins/assets/`. Every write stages through the
/// injected `FileStore` and commits atomically.
public actor PinStore {
    public static let stateVersion = 1
    public static let stateFilename = "state.json"
    public static let assetsDirectory = "assets"
    public static let minOpacity = 0.2

    private let root: URL
    private let files: any FileStore
    private var pins: [PinRecord] = []
    private var loaded = false
    /// Set when the stored state came from a newer writer. Mutations
    /// refuse so the newer file is never rewritten as this version.
    private var readOnlyNewerState = false

    public init(root: URL, files: any FileStore) {
        self.root = root
        self.files = files
    }

    private var stateURL: URL {
        root.appendingPathComponent(Self.stateFilename, isDirectory: false)
    }

    private var assetsURL: URL {
        root.appendingPathComponent(Self.assetsDirectory, isDirectory: true)
    }

    /// Loads persisted state. A missing file means no pins; a corrupt
    /// file loads empty without overwriting the stored bytes. State
    /// from a newer writer is preserved read-only: no mutation runs,
    /// so a downgrade can never rewrite the file as this build's older
    /// version and lose records.
    public func load() async {
        if loaded {
            return
        }
        loaded = true
        guard let data = try? Data(contentsOf: stateURL),
            let stored = try? JSONDecoder().decode(PinStateFile.self, from: data)
        else {
            pins = []
            return
        }
        guard stored.version <= Self.stateVersion else {
            pins = []
            readOnlyNewerState = true
            return
        }
        // Drop records whose asset is gone; keep the rest.
        pins = stored.pins.filter { record in
            FileManager.default.fileExists(atPath: assetsURL.appendingPathComponent(record.assetFilename).path)
        }
    }

    public func allPins() async -> [PinRecord] {
        await load()
        return pins
    }

    public func pin(id: UUID) async -> PinRecord? {
        await load()
        return pins.first { $0.id == id }
    }

    /// Adds a pin, copying `pngData` into owned assets. The asset copy
    /// is what survives history pruning and source-file moves.
    @discardableResult
    public func add(
        displayName: String, pngData: Data, pixelWidth: Int, pixelHeight: Int, frame: StoredRect
    ) async throws -> PinRecord {
        await load()
        guard !readOnlyNewerState else {
            throw OCError(code: .pinFailed, details: ["reason": "newer-state-read-only"])
        }
        guard !pngData.isEmpty, pixelWidth > 0, pixelHeight > 0 else {
            throw OCError(code: .pinFailed, details: ["reason": "empty-asset"])
        }
        try FileManager.default.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        let id = UUID()
        let filename = "\(id.uuidString).png"
        let staged = try await files.stage(filename: filename, data: pngData)
        do {
            try await files.commit(staged, to: assetsURL.appendingPathComponent(filename))
        } catch {
            await files.cancel(staged)
            throw OCError(code: .pinFailed, details: ["underlying": String(describing: error)])
        }
        let record = PinRecord(
            id: id, displayName: displayName, assetFilename: filename,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight, frame: frame)
        pins.append(record)
        try await persist()
        return record
    }

    /// Updates view state (frame/opacity/lock/hidden). Asset bytes are
    /// immutable: view edits never rewrite them.
    public func update(_ record: PinRecord) async throws {
        await load()
        guard !readOnlyNewerState else {
            throw OCError(code: .pinFailed, details: ["reason": "newer-state-read-only"])
        }
        guard let position = pins.firstIndex(where: { $0.id == record.id }) else {
            throw OCError(code: .pinAssetMissing)
        }
        var clamped = record
        clamped.opacity = min(1, max(Self.minOpacity, record.opacity))
        pins[position] = clamped
        try await persist()
    }

    /// Removes one pin and its owned asset.
    public func remove(id: UUID) async throws {
        await load()
        guard !readOnlyNewerState else {
            throw OCError(code: .pinFailed, details: ["reason": "newer-state-read-only"])
        }
        guard let position = pins.firstIndex(where: { $0.id == id }) else {
            return
        }
        let record = pins.remove(at: position)
        try? FileManager.default.removeItem(at: assetsURL.appendingPathComponent(record.assetFilename))
        try await persist()
    }

    /// Removes every pin and asset. History and projects are untouched.
    public func clear() async throws {
        await load()
        guard !readOnlyNewerState else {
            throw OCError(code: .pinFailed, details: ["reason": "newer-state-read-only"])
        }
        pins = []
        try? FileManager.default.removeItem(at: assetsURL)
        try await persist()
    }

    public func assetData(id: UUID) async throws -> Data {
        await load()
        guard let record = pins.first(where: { $0.id == id }) else {
            throw OCError(code: .pinAssetMissing)
        }
        let url = assetsURL.appendingPathComponent(record.assetFilename)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw OCError(code: .pinAssetMissing)
        }
        return data
    }

    public func assetURL(id: UUID) async throws -> URL {
        await load()
        guard let record = pins.first(where: { $0.id == id }) else {
            throw OCError(code: .pinAssetMissing)
        }
        let url = assetsURL.appendingPathComponent(record.assetFilename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OCError(code: .pinAssetMissing)
        }
        return url
    }

    private func persist() async throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(PinStateFile(version: Self.stateVersion, pins: pins))
        } catch {
            throw OCError(code: .pinFailed, details: ["reason": "state-encode"])
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let staged = try await files.stage(filename: Self.stateFilename, data: data)
        do {
            try await files.commit(staged, to: stateURL)
        } catch {
            await files.cancel(staged)
            throw OCError(code: .pinFailed, details: ["underlying": String(describing: error)])
        }
    }
}
