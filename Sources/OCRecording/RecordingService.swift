import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// The recording orchestrator (REC-01…13): owns the state machine,
/// timebase, bounded queues, writers, journal, mute spans, staging,
/// verification, and post-stop export. Sources are injected; the live
/// adapters run SCStream/AVFoundation while tests inject scripted
/// pumps. Post-stop export is the default: stop finalizes the source
/// bundle first, then renders the flattened file with
/// progress/cancel.
public actor RecordingService {
    let config: RecordingConfig
    let geometry: OutputGeometry
    let countdownSeconds: Int
    let screen: any ScreenSource
    let systemAudioStream: AsyncStream<AudioFrame>?
    let mic: (any AudioSource)?
    let camera: (any CameraSource)?
    let events: (any InputEventSource)?
    let stagingRoot: URL
    let retainedRoot: URL
    let presenterOverlay: PresenterOverlayNote
    let callbacks: RecordingCallbacks

    var machine = RecordingStateMachine()
    var timebase = RecordingTimebase(startHostTime: 0)
    var stagingDir: URL?
    var journal = EventJournal()
    var spillWriter: JournalSpillWriter?
    var fatal: OCError?

    var videoQueue: BoundedFrameQueue<VideoFrame>?
    var micQueue: BoundedFrameQueue<AudioFrame>?
    var systemQueue: BoundedFrameQueue<AudioFrame>?
    var cameraQueue: BoundedFrameQueue<VideoFrame>?

    var screenWriter: MP4FileWriter?
    var micWriter: AudioTrackWriter?
    var systemWriter: AudioTrackWriter?
    var cameraWriter: MP4FileWriter?
    var outputWidth = 0
    var outputHeight = 0
    var outputFactor = 1.0
    var scaler: FrameScaler?
    var cameraSize = (width: 0, height: 0)
    var micSegments: [String] = []
    var micSegmentStarts: [Double] = []
    var systemStartOutput = 0.0
    var screenStartOutput = 0.0
    var systemFramesWritten = false
    var cameraFramesWritten = false
    var micSegmentIndex = 0
    var micRate = 0.0
    var micChannels = 0

    var micMuted = false
    var muteStartHost = 0.0
    /// Closed mic-mute spans in host time. Mute membership is decided
    /// by each SAMPLE's host time, never by drain-time state, so
    /// buffers captured during a mute but queued past the unmute are
    /// still suppressed (plan §5.11).
    var closedMuteSpans: [(start: Double, end: Double)] = []
    var micSilentSince: Double?
    var micSilentReported = false
    var lastOutputTime = 0.0
    var screenFramesWritten = 0
    var pausedDropped = 0
    var backpressureDropped = 0
    var backpressureDroppedAudio = 0
    var pumpsDone = 0
    var pumpsTotal = 0
    /// First unexpected platform stream stop of this run, surfaced via
    /// `RecordingCallbacks.onStreamStopped` once.
    var unexpectedStopReason: String?
    var tasks: [Task<Void, Never>] = []
    var failureRecovery: Task<Void, Never>?
    var countdownSleepTask: Task<Void, Error>?
    var pendingWriterFinishes: [Task<Void, Never>] = []
    /// True once live sources have run: they are one-shot, so a second
    /// `start()` on the same service throws instead of recording
    /// nothing (restart flows build a fresh service).
    var sourcesConsumed = false

    public init(
        config: RecordingConfig,
        geometry: OutputGeometry,
        countdownSeconds: Int = 0,
        screen: any ScreenSource,
        systemAudio: AsyncStream<AudioFrame>? = nil,
        mic: (any AudioSource)? = nil,
        camera: (any CameraSource)? = nil,
        events: (any InputEventSource)? = nil,
        stagingRoot: URL,
        retainedRoot: URL,
        presenterOverlay: PresenterOverlayNote = PresenterOverlayNote(),
        callbacks: RecordingCallbacks = RecordingCallbacks()
    ) {
        self.config = config
        self.geometry = geometry
        self.countdownSeconds = max(countdownSeconds, 0)
        self.screen = screen
        systemAudioStream = systemAudio
        self.mic = mic
        self.camera = camera
        self.events = events
        self.stagingRoot = stagingRoot
        self.retainedRoot = retainedRoot
        self.presenterOverlay = presenterOverlay
        self.callbacks = callbacks
    }

    // MARK: - Introspection

    public var phase: RecordingPhase {
        machine.phase
    }

    public var isMicMuted: Bool {
        micMuted
    }

    public var fatalError: OCError? {
        fatal
    }

    /// Output-mapped elapsed seconds (HUD/menu-bar timer).
    public func elapsedOutputTime() -> Double {
        guard machine.isRecording || machine.phase == .paused else {
            return lastOutputTime
        }
        return timebase.outputTime(for: RecordingClock.now())
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard fatal == nil else {
            throw fatal ?? OCError(code: .recordingFailed, details: ["stage": "start"])
        }
        try machine.beginCountdown(seconds: countdownSeconds)
        callbacks.onPhase?(machine.phase)
        do {
            try checkDisk()
            let staging = try makeStaging()
            stagingDir = staging
            spillWriter = try JournalSpillWriter(directory: staging)
            try await runCountdown()
            try machine.beginRecording()
            callbacks.onPhase?(machine.phase)
            prepareQueues()
            try await startSources()
            if screenFramesWritten == 0, !systemFramesWritten, micSegments.isEmpty, !cameraFramesWritten {
                timebase = RecordingTimebase(startHostTime: RecordingClock.now())
            }
        } catch {
            await discardWork()
            machine.resetToIdle()
            callbacks.onPhase?(machine.phase)
            throw error
        }
    }

    private func runCountdown() async throws {
        guard countdownSeconds > 0 else {
            return
        }
        var remaining: Int? = countdownSeconds
        callbacks.onCountdownTick?(countdownSeconds)
        while let current = remaining {
            let sleepTask = Task<Void, Error> {
                try await Task.sleep(for: .seconds(1))
            }
            countdownSleepTask = sleepTask
            do {
                try await sleepTask.value
            } catch is CancellationError {
                countdownSleepTask = nil
                throw OCError(code: .recordingCancelled, details: ["stage": "countdown"])
            }
            countdownSleepTask = nil
            guard machine.phase == .countdown(remainingSeconds: current) else {
                throw OCError(code: .recordingCancelled, details: ["stage": "countdown"])
            }
            remaining = try machine.tickCountdown()
            if let next = remaining {
                callbacks.onCountdownTick?(next)
            }
        }
    }

    private func prepareQueues() {
        timebase = RecordingTimebase(startHostTime: RecordingClock.now())
        videoQueue = BoundedFrameQueue(capacity: config.limits.maxVideoQueueFrames)
        if mic != nil {
            micQueue = BoundedFrameQueue(capacity: config.limits.maxAudioBuffers)
        }
        if systemAudioStream != nil {
            systemQueue = BoundedFrameQueue(capacity: config.limits.maxAudioBuffers)
        }
        if camera != nil {
            cameraQueue = BoundedFrameQueue(capacity: config.limits.maxCameraFrames)
        }
    }

    /// Records and reports one unexpected platform stream stop. The
    /// stop itself already finishes the frame streams, so finalization
    /// proceeds normally — this only makes the truncation visible.
    func noteUnexpectedStop(reason: String) {
        guard unexpectedStopReason == nil else {
            return
        }
        unexpectedStopReason = reason
        callbacks.onStreamStopped?(reason)
    }

    public func pause() {
        do {
            try machine.pause()
        } catch {
            return
        }
        timebase.notePause(at: RecordingClock.now())
        callbacks.onPhase?(machine.phase)
    }

    public func resume() {
        do {
            try machine.resume()
        } catch {
            return
        }
        timebase.noteResume(at: RecordingClock.now())
        callbacks.onPhase?(machine.phase)
    }

    /// Live mic mute (REC-04/11): muted samples are omitted from the
    /// retained mic track as well as the mix (the journal span drives
    /// export silence), so post-recording gain can never recover them.
    /// Records a camera edit decision (shape/rect/mirror/fullscreen)
    /// at the current output time. No-ops unless recording or paused;
    /// decisions are edit metadata, never destructive changes.
    public func recordCameraDecision(_ decision: CameraEditDecision) {
        guard machine.isRecording || machine.phase == .paused else {
            return
        }
        appendJournal(
            JournalEvent(
                kind: .camera, outputTime: lastOutputTime, camera: decision))
    }

    public func setMicMuted(_ muted: Bool) {
        guard config.mic != nil else {
            return
        }
        let now = RecordingClock.now()
        if muted, !micMuted {
            micMuted = true
            muteStartHost = now
        } else if !muted, micMuted {
            micMuted = false
            closedMuteSpans.append((muteStartHost, now))
            appendMuteSpan(from: muteStartHost, to: now)
        }
    }

    /// True when a sample captured at `hostTime` falls inside any mic
    /// mute span (open or closed). This is the single mute predicate.
    func isMutedSample(hostTime: Double) -> Bool {
        if micMuted, hostTime >= muteStartHost {
            return true
        }
        return closedMuteSpans.contains { hostTime >= $0.start && hostTime < $0.end }
    }

    /// Discard-and-restart (REC-10): drops staged work, then starts a
    /// fresh session with the same configuration.
    public func restart() async throws {
        guard !sourcesConsumed, machine.phase != .finalizing else {
            throw OCError(code: .recordingFailed, details: ["stage": "sources-one-shot"])
        }
        await discardWork()
        try machine.discard()
        callbacks.onPhase?(machine.phase)
        resetRunState()
        try await start()
    }

    /// Discards staged work without producing output. Canceled output
    /// never reaches final destinations or history.
    public func discard() async {
        guard machine.phase != .finalizing else { return }
        countdownSleepTask?.cancel()
        countdownSleepTask = nil
        await failureRecovery?.value
        guard machine.phase != .finalizing else { return }
        machine.resetToIdle()
        await discardWork()
        callbacks.onPhase?(machine.phase)
        resetRunState()
        failureRecovery = nil
    }

    var idleCount = 0
}
