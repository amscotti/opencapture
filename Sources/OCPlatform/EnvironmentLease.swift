import AppKit
import Foundation
import OCCore

/// One environmental condition a capture session can request.
///
/// Clauses degrade honestly: when the OS offers no supported way to
/// apply a clause, the lease reports it as degraded or unsupported
/// and the capture continues without it rather than failing.
public enum EnvironmentClause: String, Sendable, CaseIterable {
    /// Hide Finder desktop icons for the session duration.
    case hideDesktopIcons
    /// Suppress notification banners for the session duration.
    case doNotDisturb
    /// Keep our own UI out of the capture (deactivate + hide).
    case suppressOwnActivation
    /// Hold the display awake for a recording.
    case preventDisplaySleep
    /// Prevent display dimming (shares the display-sleep hold).
    case disableDimming
    /// Run the user's Focus Shortcut around a recording.
    case focusBridge
}

public enum ClauseStatus: Sendable, Equatable {
    case applied
    /// Applied through a fallback instead of the primary mechanism.
    case degraded(reason: String)
    /// Could not be applied; the capture continues without it.
    case unsupported(reason: String)
}

/// Applies and releases environment clauses. The live applier
/// reports desktop-wide clauses unsupported (no approved mechanism)
/// and drives NSApp for the focus guard; tests inject fakes.
public protocol EnvironmentApplier: Sendable {
    func apply(_ clause: EnvironmentClause) async -> ClauseStatus
    func release(_ clause: EnvironmentClause) async throws
}

/// A held set of environment clauses. Acquire before the capture,
/// release after: release runs in reverse acquisition order and
/// reports the first release failure without skipping the rest.
public struct EnvironmentLease: Sendable {
    public var clauses: [EnvironmentClause]
    public var statuses: [EnvironmentClause: ClauseStatus]

    public init(clauses: [EnvironmentClause], statuses: [EnvironmentClause: ClauseStatus]) {
        self.clauses = clauses
        self.statuses = statuses
    }

    public static func acquire(
        _ clauses: [EnvironmentClause],
        using applier: some EnvironmentApplier
    ) async -> EnvironmentLease {
        var statuses: [EnvironmentClause: ClauseStatus] = [:]
        for clause in clauses {
            statuses[clause] = await applier.apply(clause)
        }
        return EnvironmentLease(clauses: clauses, statuses: statuses)
    }

    /// Releases applied clauses in reverse order. Degraded clauses
    /// were applied through a fallback, so they release too;
    /// unsupported clauses never applied and are skipped.
    public func release(using applier: some EnvironmentApplier) async throws {
        var firstFailure: Error?
        for clause in clauses.reversed() {
            switch statuses[clause] {
            case .applied, .degraded:
                do {
                    try await applier.release(clause)
                } catch {
                    firstFailure = firstFailure ?? error
                }
            case .unsupported, .none:
                continue
            }
        }
        if let firstFailure {
            throw OCError(
                code: .environmentRestoreSkipped,
                details: ["underlying": String(describing: firstFailure)])
        }
    }

    /// Clauses that ended up less than fully applied, for the result
    /// note shown after capture.
    public var degradedClauses: [(clause: EnvironmentClause, status: ClauseStatus)] {
        clauses.compactMap { clause in
            guard let status = statuses[clause], status != .applied else {
                return nil
            }
            return (clause, status)
        }
    }
}
