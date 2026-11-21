import AVFoundation
import CoreMedia
import Foundation
import OCCore

/// One selectable media device (REC-04/06 settings pickers). Stable
/// unique ID plus display name; enumeration works unprivileged while
/// opening a device prompts.
public struct MediaDevice: Sendable, Hashable, Equatable {
    public let uniqueID: String
    public let name: String
    /// True when this is the system's default device for its media
    /// type (the fallback when a remembered device is gone).
    public let isDefault: Bool

    public init(uniqueID: String, name: String, isDefault: Bool = false) {
        self.uniqueID = uniqueID
        self.name = name
        self.isDefault = isDefault
    }
}

/// Device enumeration over `AVCaptureDevice`. Pure queries: opening
/// a device (and its prompt) happens only in the live recorders.
public enum MediaDevices {
    public static func audioInputs() -> [MediaDevice] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified)
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        return session.devices.map {
            MediaDevice(uniqueID: $0.uniqueID, name: $0.localizedName, isDefault: $0.uniqueID == defaultID)
        }
    }

    public static func cameras() -> [MediaDevice] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified)
        let defaultID = AVCaptureDevice.default(for: .video)?.uniqueID
        return session.devices.map {
            MediaDevice(uniqueID: $0.uniqueID, name: $0.localizedName, isDefault: $0.uniqueID == defaultID)
        }
    }

    public static func audioDevice(uniqueID: String?) -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified
        ).devices
        if let uniqueID, let match = devices.first(where: { $0.uniqueID == uniqueID }) {
            return match
        }
        return AVCaptureDevice.default(for: .audio) ?? devices.first
    }

    public static func cameraDevice(uniqueID: String?) -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
        if let uniqueID, let match = devices.first(where: { $0.uniqueID == uniqueID }) {
            return match
        }
        return AVCaptureDevice.default(for: .video) ?? devices.first
    }
}

/// Live microphone source over AVFoundation (REC-04): the permanent
/// macOS 14 path (SCK-native mic is macOS 15+ only and promises
/// nothing about pause mapping or separate-track retention). Device
/// channels are preserved verbatim; mono conversion happens at
/// export. Format changes (USB unplug/replug) surface on
/// `formatChanges` so the service can segment the retained track.
public final class LiveMicRecorder: NSObject, AudioSource, @unchecked Sendable {
    private let lock = NSLock()
    private var session: AVCaptureSession?
    private var cancelled = false
    private var framesContinuation: AsyncStream<AudioFrame>.Continuation?
    private var formatsContinuation: AsyncStream<AudioFormatChange>.Continuation?
    private var observers: [NSObjectProtocol] = []
    private let requestedUID: String?

    public let frames: AsyncStream<AudioFrame>
    public let formatChanges: AsyncStream<AudioFormatChange>
    public var onUnexpectedStop: (@Sendable (String) -> Void)?

    public init(deviceUID: String? = nil) {
        requestedUID = deviceUID
        var framesBox: AsyncStream<AudioFrame>.Continuation?
        frames = AsyncStream(bufferingPolicy: MediaStreamPolicy.audioFrames) { framesBox = $0 }
        framesContinuation = framesBox
        var formatsBox: AsyncStream<AudioFormatChange>.Continuation?
        formatChanges = AsyncStream(bufferingPolicy: MediaStreamPolicy.formatChanges) {
            formatsBox = $0
        }
        formatsContinuation = formatsBox
        super.init()
    }

    public func start() async throws {
        if lock.withLock({ cancelled }) {
            throw OCError(code: .recordingCancelled, details: ["stage": "mic-start"])
        }
        guard let device = MediaDevices.audioDevice(uniqueID: requestedUID) else {
            throw OCError(code: .recordingDeviceUnavailable, details: ["device": "microphone"])
        }
        let session = AVCaptureSession()
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw OCError(code: .recordingDeviceUnavailable, details: ["device": "microphone"])
            }
            session.addInput(input)
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else {
                throw OCError(code: .recordingDeviceUnavailable, details: ["device": "microphone"])
            }
            session.addOutput(output)
            let queue = DispatchQueue(label: "com.opencapture.mic", qos: .userInitiated)
            output.setSampleBufferDelegate(self, queue: queue)
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw RecordingErrorMapper.map(error, stage: "mic-start")
        }
        let aborted = lock.withLock {
            if cancelled { return true }
            self.session = session
            return false
        }
        if aborted {
            throw OCError(code: .recordingCancelled, details: ["stage": "mic-start"])
        }
        observeSession(session: session, device: device)
        let started = await startCaptureSession(CaptureSessionBox(session: session)) { [lock] in
            lock.withLock { self.cancelled }
        }
        if !started {
            lock.withLock { self.session = nil }
            removeObservers()
            throw OCError(code: .recordingCancelled, details: ["stage": "mic-start"])
        }
    }

    public func stop() async {
        let session: AVCaptureSession? = lock.withLock {
            cancelled = true
            let session = self.session
            self.session = nil
            return session
        }
        removeObservers()
        if let session {
            await runOnCaptureQueue(CaptureSessionBox(session: session)) { $0.session.stopRunning() }
        }
        lock.withLock {
            framesContinuation?.finish()
            formatsContinuation?.finish()
            framesContinuation = nil
            formatsContinuation = nil
        }
    }

    private func removeObservers() {
        let existing: [NSObjectProtocol] = lock.withLock {
            let list = observers
            observers = []
            return list
        }
        for observer in existing {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func observeSession(session: AVCaptureSession, device: AVCaptureDevice) {
        let center = NotificationCenter.default
        let deviceName = device.localizedName
        let format = center.addObserver(
            forName: .AVCaptureInputPortFormatDescriptionDidChange,
            object: session, queue: nil
        ) { [weak self] _ in
            self?.noteFormatChange()
        }
        let disconnected = center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: device, queue: nil
        ) { [weak self] _ in
            self?.handleDeviceDisconnected(name: deviceName)
        }
        let runtimeError = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session, queue: nil
        ) { [weak self] notification in
            let message =
                (notification.userInfo?[AVCaptureSessionErrorKey] as? Error).map { String(describing: $0) }
                ?? "mic-runtime-error"
            self?.handleSessionError(reason: message)
        }
        lock.withLock { observers = [format, disconnected, runtimeError] }
    }

    private func handleDeviceDisconnected(name: String) {
        noteFormatChange()
        onUnexpectedStop?("mic-disconnected:\(name)")
    }

    private func handleSessionError(reason: String) {
        lock.withLock {
            framesContinuation?.finish()
            formatsContinuation?.finish()
            framesContinuation = nil
            formatsContinuation = nil
        }
        onUnexpectedStop?(reason)
    }

    private func noteFormatChange() {
        // The next delivered buffer carries the new format; the
        // service segments the track when it observes a change.
        _ = lock.withLock {
            formatsContinuation?.yield(
                AudioFormatChange(hostTime: RecordingClock.now(), sampleRate: 0, channels: 0))
        }
    }
}

extension LiveMicRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        _ = output
        _ = connection
        let hostTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let (rate, channels) = Self.describe(sampleBuffer)
        let arrival = RecordingClock.now()
        _ = lock.withLock {
            framesContinuation?.yield(
                AudioFrame(
                    sampleBuffer: sampleBuffer,
                    hostTime: hostTime.isFinite && hostTime > 0 ? hostTime : arrival,
                    sampleRate: rate, channels: channels))
        }
    }

    private static func describe(_ sampleBuffer: CMSampleBuffer) -> (Double, Int) {
        guard
            let format = CMSampleBufferGetFormatDescription(sampleBuffer),
            let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        else {
            return (48_000, 2)
        }
        return (basic.mSampleRate, Int(basic.mChannelsPerFrame))
    }
}
