import Carbon
import Foundation
import OCCore

/// A failed Carbon hotkey registration. The raw `OSStatus` is always
/// preserved; `meaning` interprets only codes confirmed against the SDK
/// headers or measured probes. Unknown codes stay raw, never guessed.
public struct HotkeyError: Error, Sendable, Equatable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    /// Interpreted meaning for confirmed codes.
    public enum Meaning: String, Sendable {
        /// Another registration already holds this combination
        /// (`eventHotKeyExistsErr`, measured both same-process and
        /// second-process on the development host).
        case alreadyRegistered
        case unknown
    }

    public var meaning: Meaning {
        if status == OSStatus(eventHotKeyExistsErr) {
            return .alreadyRegistered
        }
        return .unknown
    }
}

/// Result of probing whether a combination is currently registrable.
public enum HotkeyAvailability: Sendable, Equatable {
    /// A scratch exclusive reservation succeeded (and was released).
    case available
    /// The scratch reservation failed with `eventHotKeyExistsErr`: another
    /// process, or an earlier registration, holds the combination.
    case occupied(status: OSStatus)
}

/// Registration seam. Implementations run all Carbon calls on one documented
/// thread (Carbon hotkey APIs are not thread-safe); this protocol pins that
/// thread to the main actor.
public protocol HotkeyRegistry: AnyObject, Sendable {
    /// Registers `shortcut` for `action`, replacing any previous binding
    /// for that action. Throws the raw Carbon status on failure.
    @MainActor func register(action: ActionID, shortcut: Shortcut) throws(HotkeyError)
    /// Releases the binding for `action`, if any.
    @MainActor func unregister(action: ActionID)
    /// Releases every binding held by this registry.
    @MainActor func unregisterAll()
    /// Actions currently registered.
    @MainActor var registeredActions: [ActionID] { get }
    /// Fired on the main actor when a registered hotkey is pressed.
    @MainActor var onFire: ((ActionID) -> Void)? { get set }
    /// Probes registrability with a temporary exclusive reservation.
    @MainActor func checkAvailability(_ shortcut: Shortcut) -> HotkeyAvailability
}

/// Binding persistence seam. The app implements this over the settings
/// store; the engine never touches defaults directly.
public protocol HotkeyBindingStore: Sendable {
    func loadBindings() async -> [ActionID: Shortcut]
    func saveBindings(_ bindings: [ActionID: Shortcut]) async throws
}

/// Outcome of a rebind attempt.
public enum RebindOutcome: Sendable, Equatable {
    /// The new binding (nil clears) is live and persisted.
    case applied(previous: Shortcut?)
    /// Rejected before touching registration or storage.
    case rejected(ShortcutValidation)
    /// Registration failed and storage still holds the previous state.
    /// `kept` is the restored previous binding, or nil when there was no
    /// previous binding or its rollback failed (the action is unbound).
    case registrationFailed(HotkeyError, kept: Shortcut?)
    /// The new binding (nil clears) is live but persistence failed, so it
    /// will not survive relaunch; storage still holds the previous state.
    /// `live` echoes the live binding; `details` carries the store error's
    /// description (the seam throws untyped, so the typed error is kept as
    /// diagnostics rather than a cross-module dependency).
    case persistenceFailed(details: String, live: Shortcut?)
}

/// Coordinates validation, registration with rollback, and persistence.
///
/// All entry points are main-actor isolated: Carbon registration happens on
/// exactly one thread, and UI state mirrors `bindings()` after each call.
@MainActor
public final class HotkeyController {
    private let registry: any HotkeyRegistry
    private let store: any HotkeyBindingStore
    private var bindings: [ActionID: Shortcut] = [:]

    public init(registry: any HotkeyRegistry, store: any HotkeyBindingStore) {
        self.registry = registry
        self.store = store
    }

    /// Current live bindings.
    public func currentBindings() -> [ActionID: Shortcut] {
        bindings
    }

    /// Loads persisted bindings and registers each for the eligible action
    /// set. Actions without a persisted binding stay unbound. A persisted
    /// binding that fails to register is reported and skipped; it does not
    /// block the remaining actions.
    @discardableResult
    public func activate(eligible: [ActionID]) async -> [ActionID: HotkeyError] {
        var failures: [ActionID: HotkeyError] = [:]
        let persisted = await store.loadBindings()
        for action in eligible {
            guard let shortcut = persisted[action] else {
                continue
            }
            do {
                try registry.register(action: action, shortcut: shortcut)
                bindings[action] = shortcut
            } catch {
                failures[action] = error
            }
        }
        registry.onFire = { [weak self] action in
            self?.fire(action)
        }
        return failures
    }

    /// Handler invoked for fired hotkeys. The app sets this to dispatch
    /// through the shared command dispatcher.
    public var onFire: ((ActionID) -> Void)?

    private func fire(_ action: ActionID) {
        onFire?(action)
    }

    /// Validates, registers (nil clears), and persists. On registration
    /// failure the previous binding is restored when its rollback succeeds
    /// and storage is untouched; when rollback itself fails the action stays
    /// unbound. A live-but-unpersisted change reports persistenceFailed.
    public func rebind(action: ActionID, to candidate: Shortcut?) async -> RebindOutcome {
        let validation = ShortcutValidator.validate(candidate, action: action, existing: bindings)
        guard validation == .valid else {
            return .rejected(validation)
        }
        let previous = bindings[action]
        registry.unregister(action: action)
        bindings[action] = nil
        if let candidate {
            do {
                try registry.register(action: action, shortcut: candidate)
            } catch {
                var kept: Shortcut?
                if let previous {
                    do {
                        try registry.register(action: action, shortcut: previous)
                        bindings[action] = previous
                        kept = previous
                    } catch {
                        // Rollback failed: the action stays unbound so the live
                        // registry, `bindings`, and the outcome agree.
                    }
                }
                return .registrationFailed(error, kept: kept)
            }
            bindings[action] = candidate
        }
        do {
            try await store.saveBindings(bindings)
        } catch {
            return .persistenceFailed(details: String(describing: error), live: candidate)
        }
        return .applied(previous: previous)
    }

    /// Probes whether `candidate` can currently be registered. The action's
    /// own current binding always reports available so re-confirming an
    /// unchanged binding never warns.
    public func availability(of candidate: Shortcut, for action: ActionID) -> HotkeyAvailability {
        if bindings[action] == candidate {
            return .available
        }
        return registry.checkAvailability(candidate)
    }

    /// Releases registrations without touching persisted bindings.
    /// Used on the way out; bindings reload on next launch.
    public func shutdown() {
        registry.unregisterAll()
    }

    /// Clears every binding and persists the empty map. Live state is
    /// cleared before the save; when persistence fails the error is thrown
    /// so the caller can warn that the clear may not survive relaunch.
    public func resetAll() async throws {
        registry.unregisterAll()
        bindings = [:]
        try await store.saveBindings(bindings)
    }
}
