import AVFoundation
import CoreMedia
import Foundation
import OCCore

/// Live camera source over AVFoundation (REC-06): full-frame BGRA
/// pixels on the shared host clock. Shape/position/mirror/fullscreen
/// are edit decisions applied at export, never here.
public final class LiveCameraRecorder: NSObject, CameraSource, @unchecked Sendable {
    private let lock = NSLock()
    private var session: AVCaptureSession?
    private var cancelled = false
    private var continuation: AsyncStream<VideoFrame>.Continuation?
    private var observers: [NSObjectProtocol] = []
    private let requestedUID: String?

    public let frames: AsyncStream<VideoFrame>
    public var onUnexpectedStop: (@Sendable (String) -> Void)?

    public init(deviceUID: String? = nil) {
        requestedUID = deviceUID
        var box: AsyncStream<VideoFrame>.Continuation?
        frames = AsyncStream(bufferingPolicy: MediaStreamPolicy.cameraFrames) { box = $0 }
        continuation = box
        super.init()
    }

    public func start() async throws {
        if lock.withLock({ cancelled }) {
            throw OCError(code: .recordingCancelled, details: ["stage": "camera-start"])
        }
        guard let device = MediaDevices.cameraDevice(uniqueID: requestedUID) else {
            throw OCError(code: .recordingDeviceUnavailable, details: ["device": "camera"])
        }
        let session = try configureSession(device: device)
        let aborted = lock.withLock {
            if cancelled { return true }
            self.session = session
            return false
        }
        if aborted {
            throw OCError(code: .recordingCancelled, details: ["stage": "camera-start"])
        }
        observeSession(session: session, device: device)
        let started = await startCaptureSession(CaptureSessionBox(session: session)) { [lock] in
            lock.withLock { self.cancelled }
        }
        if !started {
            lock.withLock { self.session = nil }
            removeObservers()
            throw OCError(code: .recordingCancelled, details: ["stage": "camera-start"])
        }
    }

    private func configureSession(device: AVCaptureDevice) throws -> AVCaptureSession {
        let session = AVCaptureSession()
        session.sessionPreset = .high
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw OCError(code: .recordingDeviceUnavailable, details: ["device": "camera"])
            }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            output.alwaysDiscardsLateVideoFrames = false
            guard session.canAddOutput(output) else {
                throw OCError(code: .recordingDeviceUnavailable, details: ["device": "camera"])
            }
            session.addOutput(output)
            let queue = DispatchQueue(label: "com.opencapture.camera", qos: .userInitiated)
            output.setSampleBufferDelegate(self, queue: queue)
            return session
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw RecordingErrorMapper.map(error, stage: "camera-start")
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
            continuation?.finish()
            continuation = nil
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
        let disconnected = center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: device, queue: nil
        ) { [weak self] _ in
            self?.handleInterruption(reason: "camera-disconnected:\(deviceName)")
        }
        let runtimeError = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session, queue: nil
        ) { [weak self] notification in
            let message =
                (notification.userInfo?[AVCaptureSessionErrorKey] as? Error).map { String(describing: $0) }
                ?? "camera-runtime-error"
            self?.handleInterruption(reason: message)
        }
        lock.withLock { observers = [disconnected, runtimeError] }
    }

    private func handleInterruption(reason: String) {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
        onUnexpectedStop?(reason)
    }
}

extension LiveCameraRecorder: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        _ = output
        _ = connection
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let hostTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let arrival = RecordingClock.now()
        _ = lock.withLock {
            continuation?.yield(
                VideoFrame(
                    pixelBuffer: pixels,
                    hostTime: hostTime.isFinite && hostTime > 0 ? hostTime : arrival))
        }
    }
}

/// Sendable box for the non-Sendable capture session: start/stop run
/// serialized on `captureSessionQueue` without capturing the session directly.
final class CaptureSessionBox: @unchecked Sendable {
    let session: AVCaptureSession

    init(session: AVCaptureSession) {
        self.session = session
    }
}

private let captureSessionQueue = DispatchQueue(
    label: "com.opencapture.avcapture.lifecycle", qos: .userInitiated)

func runOnCaptureQueue(
    _ boxed: CaptureSessionBox, _ work: @escaping @Sendable (CaptureSessionBox) -> Void
) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        captureSessionQueue.async {
            work(boxed)
            continuation.resume()
        }
    }
}

func startCaptureSession(
    _ boxed: CaptureSessionBox, isCancelled: @escaping @Sendable () -> Bool
) async -> Bool {
    await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        captureSessionQueue.async {
            guard !isCancelled() else {
                continuation.resume(returning: false)
                return
            }
            boxed.session.startRunning()
            if isCancelled() {
                boxed.session.stopRunning()
                continuation.resume(returning: false)
                return
            }
            continuation.resume(returning: true)
        }
    }
}
