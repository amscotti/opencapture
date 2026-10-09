import AppKit
import Foundation
import OCCore

/// Capture sound feedback (WF-07): an optional subtle sound on capture,
/// gated by the sounds preference. No repeated spam: callers play once
/// per completed capture.
public struct SoundService: Sendable {
    /// Candidate system sounds in preference order. The first
    /// resolvable name wins; resolution never crashes headless.
    public static let candidates = ["Grab", "Tink", "Pop"]

    public init() {}

    /// Resolves the playable sound name, or nil when none exists.
    public func resolveSoundName() -> String? {
        Self.candidates.first { NSSound(named: $0) != nil }
    }

    /// Plays the capture sound once. Fire-and-forget: a missing sound
    /// is a silent no-op, never an error surface.
    public func playCaptureSound() {
        guard let name = resolveSoundName() else {
            return
        }
        NSSound(named: name)?.play()
    }

    /// Plays one countdown tick. Prefers the short system tick and
    /// falls back to the capture sound; headless silence is a
    /// no-op, never an error surface.
    public func playTickSound() {
        let name = NSSound(named: "Tink") != nil ? "Tink" : resolveSoundName()
        guard let name else {
            return
        }
        NSSound(named: name)?.play()
    }
}
