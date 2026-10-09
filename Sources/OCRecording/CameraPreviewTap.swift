import CoreGraphics
import Foundation

/// Throttled camera preview tap (REC-06): wraps a camera source,
/// passes every frame downstream untouched, and forwards at most
/// one preview image per `minInterval` of frame host-time to
/// `onPreview`. The live bubble renders previews; the service still
/// consumes the full stream, so monitoring never thins the record.
public final class CameraPreviewTap: CameraSource, @unchecked Sendable {
    private let inner: any CameraSource
    private let box: PreviewTapBox

    public let frames: AsyncStream<VideoFrame>

    public var minInterval: Double {
        box.minInterval
    }

    public var onPreview: (@Sendable (CGImage) -> Void)? {
        get { box.onPreview }
        set { box.onPreview = newValue }
    }

    public init(wrapping inner: any CameraSource, minInterval: Double = 0.1) {
        self.inner = inner
        let box = PreviewTapBox(minInterval: max(minInterval, 0))
        self.box = box
        frames = AsyncStream(bufferingPolicy: MediaStreamPolicy.cameraFrames) { continuation in
            box.downstream = continuation
            Task { [inner, box] in
                for await frame in inner.frames {
                    box.handle(frame)
                    continuation.yield(frame)
                }
                continuation.finish()
            }
        }
    }

    public func start() async throws {
        try await inner.start()
    }

    public func stop() async {
        await inner.stop()
        box.finish()
    }
}

/// Lock-guarded tap state: the preview sink, the downstream
/// continuation, and the last forwarded host-time.
private final class PreviewTapBox: @unchecked Sendable {
    let minInterval: Double
    private let lock = NSLock()
    private var continuation: AsyncStream<VideoFrame>.Continuation?
    private var sink: (@Sendable (CGImage) -> Void)?
    private var lastForwardedHost: Double?

    init(minInterval: Double) {
        self.minInterval = minInterval
    }

    var downstream: AsyncStream<VideoFrame>.Continuation? {
        get { lock.withLock { continuation } }
        set { lock.withLock { continuation = newValue } }
    }

    var onPreview: (@Sendable (CGImage) -> Void)? {
        get { lock.withLock { sink } }
        set { lock.withLock { sink = newValue } }
    }

    func handle(_ frame: VideoFrame) {
        let sink: (@Sendable (CGImage) -> Void)? = lock.withLock {
            if let last = lastForwardedHost, frame.hostTime - last < minInterval {
                return nil
            }
            lastForwardedHost = frame.hostTime
            return self.sink
        }
        guard let sink, let image = PixelBufferConvert.toCGImage(frame.pixelBuffer) else {
            return
        }
        sink(image)
    }

    func finish() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
    }
}
