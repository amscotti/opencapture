import AppKit
import Foundation

/// Live environment applier.
///
/// Desktop-wide icon hiding has no supported mechanism (D-06), so
/// that clause always reports unsupported with the reason instead
/// of mutating Finder state: clutter control is capture-only
/// window exclusion, applied through the capture exclusion list.
/// Do-not-disturb has no public API on macOS 14, so that clause
/// always reports unsupported too. The journal persists lease
/// state for crash recovery once an approved mutation mechanism
/// exists; until then nothing writes it, and reconciliation only
/// clears stale entries left by pre-release builds.
public struct LiveEnvironmentApplier: EnvironmentApplier {
    public var journal: EnvironmentJournalStore
    public var displaySleep: DisplaySleepAssertion
    public var focusBridge: FocusBridge

    public init(
        journal: EnvironmentJournalStore = EnvironmentJournalStore.default(),
        displaySleep: DisplaySleepAssertion = DisplaySleepAssertion(),
        focusBridge: FocusBridge = FocusBridge()
    ) {
        self.journal = journal
        self.displaySleep = displaySleep
        self.focusBridge = focusBridge
    }

    public func apply(_ clause: EnvironmentClause) async -> ClauseStatus {
        switch clause {
        case .hideDesktopIcons:
            return .unsupported(reason: "desktop-wide-hiding-unavailable")
        case .doNotDisturb:
            return .unsupported(reason: "no-public-focus-api")
        case .suppressOwnActivation:
            await MainActor.run {
                NSApp.hide(nil)
            }
            return .applied
        case .preventDisplaySleep:
            displaySleep.acquire()
            return .applied
        case .disableDimming:
            // The display-sleep hold prevents the whole idle
            // progression including the dim step: same mechanism,
            // reported through the shared hold.
            displaySleep.acquire()
            return .degraded(reason: "shares-display-sleep-hold")
        case .focusBridge:
            guard focusBridge.isConfigured else {
                return .unsupported(reason: "no-shortcut-configured")
            }
            do {
                try await focusBridge.enter()
                return .applied
            } catch {
                return .degraded(reason: "shortcut-failed")
            }
        }
    }

    public func release(_ clause: EnvironmentClause) async throws {
        switch clause {
        case .hideDesktopIcons:
            // Nothing was applied (apply reports unsupported), so
            // release only clears a stale journal entry: a no-op,
            // never a blind write.
            journal.clear()
        case .doNotDisturb:
            break
        case .suppressOwnActivation:
            await MainActor.run {
                NSApp.unhide(nil)
            }
        case .preventDisplaySleep, .disableDimming:
            displaySleep.release()
        case .focusBridge:
            // Best effort: an exit failure must not fail teardown.
            try? await focusBridge.exit()
        }
    }

    /// Clears a journal left by a forced kill. No mutation mechanism
    /// exists, so there is nothing to restore: a stale entry means a
    /// pre-release build wrote it, and the live desktop was never
    /// ours to change.
    public static func reconcile(store: EnvironmentJournalStore) async {
        store.clear()
    }
}
