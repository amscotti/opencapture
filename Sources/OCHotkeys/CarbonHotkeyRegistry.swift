import Carbon
import Foundation
import OCCore

/// C callback trampoline. Carbon delivers application-target hotkey events
/// on the main thread; the pressed ID then hops to the main actor, where
/// registration state lives.
private func carbonHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else {
        return OSStatus(eventNotHandledErr)
    }
    var hotID = EventHotKeyID(signature: 0, id: 0)
    let status = GetEventParameter(
        event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotID)
    guard status == noErr else {
        return status
    }
    let registry = Unmanaged<CarbonHotkeyRegistry>.fromOpaque(userData).takeUnretainedValue()
    let pressed = hotID.id
    Task { @MainActor [registry] in
        registry.fire(hotID: pressed)
    }
    return noErr
}

/// Lock-guarded holder for live Carbon references.
///
/// The registry is main-actor isolated so every Carbon *call* on the hot
/// path runs on one thread. This box additionally lets `deinit` — which is
/// always nonisolated — release references without touching actor state.
/// All mutation is serialized by the lock; Carbon calls with these refs
/// happen either on the main actor (hot path) or during teardown, when no
/// other accessor can exist.
private final class CarbonRefBox: @unchecked Sendable {
    private let lock = NSLock()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    func store(id: UInt32, ref: EventHotKeyRef) {
        lock.withLock {
            refs[id] = ref
        }
    }

    func remove(id: UInt32) -> EventHotKeyRef? {
        lock.withLock {
            refs.removeValue(forKey: id)
        }
    }

    func removeAllRefs() -> [EventHotKeyRef] {
        lock.withLock {
            let all = Array(refs.values)
            refs = [:]
            return all
        }
    }

    func storeHandler(_ ref: EventHandlerRef) {
        lock.withLock {
            handler = ref
        }
    }

    func takeHandler() -> EventHandlerRef? {
        lock.withLock {
            let current = handler
            handler = nil
            return current
        }
    }

    var hasHandler: Bool {
        lock.withLock {
            handler != nil
        }
    }
}

/// Live Carbon hotkey registry. Every Carbon call on the hot path runs on
/// the main actor — the one documented thread for these non-thread-safe
/// APIs. Release with `unregisterAll()` before dropping the last reference;
/// `deinit` releases leftovers as a backstop.
@MainActor
public final class CarbonHotkeyRegistry: HotkeyRegistry {
    /// `OCHT` — our hotkey ID signature.
    private static let signature: FourCharCode = 0x4F43_4854
    /// `OCHS` — scratch signature for availability probes, disjoint from
    /// live registration IDs.
    private static let probeSignature: FourCharCode = 0x4F43_4853

    private let box = CarbonRefBox()
    private var idsByAction: [ActionID: UInt32] = [:]
    private var nextID: UInt32 = 0

    public var onFire: ((ActionID) -> Void)?

    public init() {}

    deinit {
        for ref in box.removeAllRefs() {
            UnregisterEventHotKey(ref)
        }
        if let handler = box.takeHandler() {
            RemoveEventHandler(handler)
        }
    }

    public var registeredActions: [ActionID] {
        Array(idsByAction.keys)
    }

    public func register(action: ActionID, shortcut: Shortcut) throws(HotkeyError) {
        unregister(action: action)
        try installHandlerIfNeeded()
        let id = allocateID()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers.rawValue,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            throw HotkeyError(status: status)
        }
        box.store(id: id, ref: ref)
        idsByAction[action] = id
    }

    public func unregister(action: ActionID) {
        guard let id = idsByAction.removeValue(forKey: action) else {
            return
        }
        if let ref = box.remove(id: id) {
            UnregisterEventHotKey(ref)
        }
    }

    public func unregisterAll() {
        idsByAction = [:]
        for ref in box.removeAllRefs() {
            UnregisterEventHotKey(ref)
        }
    }

    public func checkAvailability(_ shortcut: Shortcut) -> HotkeyAvailability {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers.rawValue,
            EventHotKeyID(signature: Self.probeSignature, id: 1),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        if status == noErr, let ref {
            UnregisterEventHotKey(ref)
            return .available
        }
        return .occupied(status: status)
    }

    fileprivate func fire(hotID: UInt32) {
        guard let action = idsByAction.first(where: { $0.value == hotID })?.key else {
            return
        }
        onFire?(action)
    }

    // MARK: - Private

    private func installHandlerIfNeeded() throws(HotkeyError) {
        if box.hasHandler {
            return
        }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installed: EventHandlerRef?
        let status = withUnsafePointer(to: &spec) { specPointer in
            InstallEventHandler(
                GetApplicationEventTarget(), carbonHotKeyHandler, 1, specPointer,
                Unmanaged.passUnretained(self).toOpaque(), &installed)
        }
        guard status == noErr, let installed else {
            throw HotkeyError(status: status)
        }
        box.storeHandler(installed)
    }

    private func allocateID() -> UInt32 {
        let used = Set(idsByAction.values)
        repeat {
            nextID &+= 1
            if nextID == 0 {
                nextID = 1
            }
        } while used.contains(nextID)
        return nextID
    }
}
