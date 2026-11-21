import AppKit
import CoreGraphics
import Foundation
import OCSettings

/// Pin fleet owner (PIN-01…07): creates floating windows from persisted
/// records, restores them across restart with display clamping, applies
/// bulk show/hide/close/unlock commands, and persists geometry.
/// Content actions (copy/save/annotate/OCR) route to the session
/// through `onAction`; the manager only owns window mechanics.
@MainActor
public final class PinManager {
    private let store: PinStore
    private var windows: [UUID: PinWindowController] = [:]
    private var records: [UUID: PinRecord] = [:]
    private var persistTasks: [UUID: Task<Void, Never>] = [:]
    private var appearance = PinAppearanceView(showsBorder: true, showsShadow: true, cornerRadius: 10)

    /// Content actions for the session. Window mechanics
    /// (close/toggleLock) are handled internally first.
    public var onAction: ((UUID, PinAction) -> Void)?

    public init(store: PinStore) {
        self.store = store
    }

    public var pinCount: Int {
        records.count
    }

    public var visiblePinCount: Int {
        windows.values.filter { $0.isVisible }.count
    }

    // MARK: - Create and restore

    /// Pins PNG image data in a new floating window, persisted.
    @discardableResult
    public func pin(
        pngData: Data, name: String, pixelWidth: Int, pixelHeight: Int, frame: CGRect? = nil
    ) async throws -> PinRecord {
        let placed = frame ?? defaultFrame(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        let record = try await store.add(
            displayName: name, pngData: pngData,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            frame: storedRect(placed))
        records[record.id] = record
        showWindow(for: record, pngData: pngData)
        return record
    }

    /// Restores persisted pins after launch or login. Frames clamp into
    /// the current visible display union; lock state restores as-is and
    /// is never silently cleared; hidden pins stay ordered out.
    public func restoreAll(visibleFrames: [CGRect]) async {
        let pins = await store.allPins()
        for record in pins {
            records[record.id] = record
            guard let data = try? await store.assetData(id: record.id),
                NSImage(data: data) != nil
            else {
                continue
            }
            var clamped = record
            clamped.frame = storedRect(
                PinGeometry.clampRestoredFrame(cgRect(record.frame), visibleFrames: visibleFrames))
            if clamped.frame != record.frame {
                try? await store.update(clamped)
                records[record.id] = clamped
            }
            showWindow(for: clamped, pngData: data, hidden: record.hidden)
        }
    }

    public func refreshAppearance(_ appearance: PinAppearanceView) {
        self.appearance = appearance
        for window in windows.values {
            window.applyAppearance(
                showsBorder: appearance.showsBorder,
                showsShadow: appearance.showsShadow,
                cornerRadius: appearance.cornerRadius)
        }
    }

    // MARK: - Bulk commands (PIN-03/04)

    /// Shows every pin. Lock state is untouched: locked pins reappear
    /// still click-through.
    public func showAll() async {
        for record in records.values {
            windows[record.id]?.show()
            if record.hidden {
                var shown = record
                shown.hidden = false
                try? await store.update(shown)
                records[record.id] = shown
            }
        }
    }

    /// Hides every pin. Ordered-out windows receive no clicks.
    public func hideAll() async {
        for record in records.values {
            windows[record.id]?.hide()
            if !record.hidden {
                var hidden = record
                hidden.hidden = true
                try? await store.update(hidden)
                records[record.id] = hidden
            }
        }
    }

    /// Closes every pin, removing their persisted records and assets.
    public func closeAll() async {
        for id in records.keys {
            await close(id: id)
        }
    }

    /// Unlocks every pin (the keyboard-reachable recovery for
    /// click-through pins, via menu). Hidden pins stay hidden.
    public func unlockAll() async {
        for record in records.values where record.locked {
            var unlocked = record
            unlocked.locked = false
            try? await store.update(unlocked)
            records[record.id] = unlocked
            windows[record.id]?.setLocked(false)
        }
    }

    // MARK: - Single-pin mechanics

    public func close(id: UUID) async {
        persistTasks.removeValue(forKey: id)?.cancel()
        windows[id]?.close()
        windows[id] = nil
        records[id] = nil
        try? await store.remove(id: id)
    }

    public func toggleLock(id: UUID) async {
        guard var record = records[id] else {
            return
        }
        record.locked.toggle()
        try? await store.update(record)
        records[id] = record
        windows[id]?.setLocked(record.locked)
    }

    public func record(id: UUID) -> PinRecord? {
        records[id]
    }

    public func imageData(id: UUID) async -> Data? {
        try? await store.assetData(id: id)
    }

    // MARK: - Private

    private func showWindow(for record: PinRecord, pngData: Data, hidden: Bool = false) {
        guard let image = NSImage(data: pngData) else {
            return
        }
        let view = PinRecordView(
            id: record.id, displayName: record.displayName,
            frame: cgRect(record.frame), opacity: record.opacity, locked: record.locked,
            hidden: record.hidden, appearance: appearance)
        let controller = PinWindowController(
            record: view,
            image: image,
            onAction: { [weak self] id, action in
                Task { @MainActor [weak self] in
                    await self?.handleAction(id: id, action: action)
                }
            },
            onGeometryChange: { [weak self] id in
                self?.schedulePersistGeometry(id: id)
            })
        windows[record.id] = controller
        if !hidden {
            controller.show()
        }
    }

    private func handleAction(id: UUID, action: PinAction) async {
        switch action {
        case .close:
            await close(id: id)
        case .toggleLock:
            await toggleLock(id: id)
        case .copy, .saveAs, .annotate, .ocr:
            onAction?(id, action)
        }
    }

    private func schedulePersistGeometry(id: UUID) {
        persistTasks[id]?.cancel()
        persistTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else {
                return
            }
            await self?.persistGeometry(id: id)
        }
    }

    private func persistGeometry(id: UUID) async {
        persistTasks[id] = nil
        guard var record = records[id], let window = windows[id] else {
            return
        }
        let nextFrame = storedRect(window.frame)
        let nextOpacity = window.opacity
        guard record.frame != nextFrame || record.opacity != nextOpacity else {
            return
        }
        record.frame = nextFrame
        record.opacity = nextOpacity
        records[id] = record
        try? await store.update(record)
    }

    private func defaultFrame(pixelWidth: Int, pixelHeight: Int) -> CGRect {
        let scale = min(1, 640 / Double(max(pixelWidth, pixelHeight)))
        let size = CGSize(
            width: max(PinGeometry.minPinSize, Double(pixelWidth) * scale),
            height: max(PinGeometry.minPinSize, Double(pixelHeight) * scale))
        let home = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return CGRect(
            x: home.midX - size.width / 2, y: home.midY - size.height / 2,
            width: size.width, height: size.height)
    }

    private func cgRect(_ stored: StoredRect) -> CGRect {
        CGRect(x: stored.minX, y: stored.minY, width: stored.width, height: stored.height)
    }

    private func storedRect(_ rect: CGRect) -> StoredRect {
        StoredRect(
            minX: Double(rect.origin.x), minY: Double(rect.origin.y),
            width: Double(rect.size.width), height: Double(rect.size.height))
    }
}
