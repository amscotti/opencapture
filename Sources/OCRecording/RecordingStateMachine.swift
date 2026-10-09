import Foundation
import OCCore

/// Recording service state machine (REC-10): start/stop/pause/resume/
/// discard-and-restart. Every transition is explicit; invalid ones
/// throw instead of silently reordering work.
public enum RecordingPhase: Sendable, Hashable, Equatable {
    case idle
    case countdown(remainingSeconds: Int)
    case recording
    case paused
    case finalizing
}

/// Owns the phase plus pause accounting. Value type so tests drive
/// transitions without a live session.
public struct RecordingStateMachine: Sendable, Equatable {
    public private(set) var phase: RecordingPhase
    /// Completed pause/resume cycles (for retiming tests).
    public private(set) var pauseCount: Int

    public init(phase: RecordingPhase = .idle, pauseCount: Int = 0) {
        self.phase = phase
        self.pauseCount = pauseCount
    }

    public var isLive: Bool {
        switch phase {
        case .countdown, .recording, .paused:
            return true
        case .idle, .finalizing:
            return false
        }
    }

    public var isRecording: Bool {
        phase == .recording
    }

    public mutating func beginCountdown(seconds: Int) throws {
        guard phase == .idle else {
            throw OCError(code: .recordingFailed, details: ["transition": "beginCountdown"])
        }
        phase = .countdown(remainingSeconds: max(seconds, 0))
    }

    /// Advances the countdown. Returns the remaining seconds, or nil
    /// when the countdown finished (the caller begins recording).
    public mutating func tickCountdown() throws -> Int? {
        guard case .countdown(let remaining) = phase else {
            throw OCError(code: .recordingFailed, details: ["transition": "tickCountdown"])
        }
        if remaining <= 1 {
            return nil
        }
        phase = .countdown(remainingSeconds: remaining - 1)
        return remaining - 1
    }

    public mutating func beginRecording() throws {
        switch phase {
        case .idle, .countdown:
            phase = .recording
        case .recording, .paused, .finalizing:
            throw OCError(code: .recordingFailed, details: ["transition": "beginRecording"])
        }
    }

    public mutating func pause() throws {
        guard phase == .recording else {
            throw OCError(code: .recordingFailed, details: ["transition": "pause"])
        }
        phase = .paused
    }

    public mutating func resume() throws {
        guard phase == .paused else {
            throw OCError(code: .recordingFailed, details: ["transition": "resume"])
        }
        phase = .recording
        pauseCount += 1
    }

    public mutating func beginFinalizing() throws {
        switch phase {
        case .recording, .paused:
            phase = .finalizing
        case .idle, .countdown, .finalizing:
            throw OCError(code: .recordingFailed, details: ["transition": "beginFinalizing"])
        }
    }

    /// Clean finish after finalization: back to idle, pause count kept
    /// for the session report.
    public mutating func finish() throws {
        guard phase == .finalizing else {
            throw OCError(code: .recordingFailed, details: ["transition": "finish"])
        }
        phase = .idle
    }

    /// Discard-and-restart (REC-10): drops staged work and returns to
    /// idle. The caller deletes staged files before creating the new
    /// session; canceled output never reaches final destinations.
    public mutating func discard() throws {
        switch phase {
        case .recording, .paused, .countdown:
            phase = .idle
        case .idle, .finalizing:
            throw OCError(code: .recordingFailed, details: ["transition": "discard"])
        }
    }
}
