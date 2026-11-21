import Foundation
import Observation

/// Peak-hold level smoother for recording meters. Fast attack
/// follows speech onsets; slow release reads as a calm meter.
/// Clipping latches when a raw sample hits full scale and clears
/// on `reset()` or when a quiet stretch passes.
public struct LevelSmoother: Sendable, Hashable, Equatable {
    /// Attack coefficient (0–1): higher follows onsets faster.
    public var attack: Double
    /// Release coefficient (0–1): lower decays slower.
    public var release: Double
    /// Raw level at or above this latches the clip indicator.
    public var clipThreshold: Double
    /// Seconds below threshold before the clip latch clears itself.
    public var clipHoldSeconds: Double

    public private(set) var level: Double
    public private(set) var isClipping: Bool
    private var quietSince: Double?

    public init(
        attack: Double = 0.6,
        release: Double = 0.08,
        clipThreshold: Double = 0.99,
        clipHoldSeconds: Double = 1.5,
        level: Double = 0
    ) {
        self.attack = attack
        self.release = release
        self.clipThreshold = clipThreshold
        self.clipHoldSeconds = clipHoldSeconds
        self.level = level
        self.isClipping = false
        self.quietSince = nil
    }

    /// Pushes a raw 0–1 level sampled at `now` (host seconds) and
    /// returns the smoothed level.
    @discardableResult
    public mutating func push(_ raw: Double, at now: Double) -> Double {
        let clamped = min(max(raw, 0), 1)
        if clamped >= level {
            level += (clamped - level) * attack
        } else {
            level += (clamped - level) * release
        }
        if clamped >= clipThreshold {
            isClipping = true
            quietSince = nil
        } else if isClipping {
            if let since = quietSince, now - since >= clipHoldSeconds {
                isClipping = false
                quietSince = nil
            } else if quietSince == nil {
                quietSince = now
            }
        }
        return level
    }

    public mutating func reset() {
        level = 0
        isClipping = false
        quietSince = nil
    }
}

/// Live HUD state for an in-progress recording: phase, elapsed
/// time, smoothed audio levels, and the actions the HUD offers.
/// The app pushes engine callbacks into this model; the view only
/// renders it.
@Observable @MainActor
public final class RecordingHUDModel {
    public enum Phase: Sendable, Hashable, Equatable {
        case countdown
        case recording
        case paused
        case finalizing
    }

    public private(set) var phase: Phase = .countdown
    public private(set) var elapsedSeconds: Double = 0
    public private(set) var micLevel: Double = 0
    public private(set) var systemLevel: Double = 0
    public private(set) var isMicMuted: Bool = false
    public private(set) var isMicClipping: Bool = false
    public private(set) var isCameraVisible: Bool = false
    public private(set) var isCameraFullscreen: Bool = false
    public private(set) var latestChord: String?
    public private(set) var isDiscarding: Bool = false
    /// Finalize/export progress 0–1 while finalizing (nil otherwise).
    public private(set) var finalizeProgress: Double?

    public var showsMicMeter: Bool = true
    public var showsSystemMeter: Bool = true

    public var onPause: (() -> Void)?
    public var onResume: (() -> Void)?
    public var onStop: (() -> Void)?
    public var onDiscard: (() -> Void)?
    public var onToggleMicMute: (() -> Void)?
    public var onToggleCamera: (() -> Void)?
    public var onToggleCameraFullscreen: (() -> Void)?

    private var micSmoother = LevelSmoother()
    private var systemSmoother = LevelSmoother()

    public init() {}

    public var showsPause: Bool {
        phase == .recording
    }

    public var showsResume: Bool {
        phase == .paused
    }

    public var isBusy: Bool {
        phase == .countdown || phase == .finalizing || isDiscarding
    }

    public func setPhase(_ phase: Phase) {
        self.phase = phase
    }

    public func tick(elapsedSeconds: Double) {
        self.elapsedSeconds = max(elapsedSeconds, 0)
    }

    public func pushLevels(mic: Double, system: Double, at now: Double) {
        micLevel = micSmoother.push(isMicMuted ? 0 : mic, at: now)
        systemLevel = systemSmoother.push(system, at: now)
        isMicClipping = micSmoother.isClipping
    }

    public func setMicMuted(_ muted: Bool) {
        isMicMuted = muted
        if muted {
            micSmoother.reset()
            micLevel = 0
            isMicClipping = false
        }
    }

    public func setCamera(visible: Bool, fullscreen: Bool) {
        isCameraVisible = visible
        isCameraFullscreen = fullscreen
    }

    public func showChord(_ chord: String?) {
        latestChord = chord
    }

    public func setDiscarding(_ discarding: Bool) {
        isDiscarding = discarding
    }

    public func setFinalizeProgress(_ progress: Double?) {
        finalizeProgress = progress.map { min(max($0, 0), 1) }
    }

    public func pause() {
        onPause?()
    }

    public func resume() {
        onResume?()
    }

    public func stop() {
        onStop?()
    }

    public func discard() {
        onDiscard?()
    }

    public func toggleMicMute() {
        onToggleMicMute?()
    }

    public func toggleCamera() {
        onToggleCamera?()
    }

    public func toggleCameraFullscreen() {
        onToggleCameraFullscreen?()
    }
}

/// Recording countdown: like the capture countdown, plus a tick
/// callback so the app can play the tick sound.
@Observable @MainActor
public final class RecordingCountdownModel {
    public private(set) var secondsRemaining: Int = 0
    public private(set) var isRunning = false
    public private(set) var isFinished = false
    public private(set) var isCancelled = false

    /// Fired after every tick (including the final one) with the
    /// new remaining count, so the app can tick audibly.
    public var onTick: ((Int) -> Void)?
    /// Fired when the user cancels the countdown.
    public var onCancel: (() -> Void)?

    public init() {}

    public func start(seconds: Int) {
        secondsRemaining = max(seconds, 0)
        isRunning = seconds > 0
        isFinished = seconds <= 0
        isCancelled = false
    }

    public func tick() {
        guard isRunning, !isCancelled else {
            return
        }
        secondsRemaining -= 1
        if secondsRemaining <= 0 {
            secondsRemaining = 0
            isRunning = false
            isFinished = true
        }
        onTick?(secondsRemaining)
    }

    public func cancel() {
        guard !isCancelled else { return }
        isRunning = false
        isCancelled = true
        onCancel?()
    }
}
