import CoreMedia
import CoreVideo
import Foundation
import OCCore

/// One screen or camera frame: pixels plus host seconds. `isIdle`
/// marks unchanged SCK frames (counted separately, never dropped).
///
/// `@unchecked Sendable` ownership: `CVPixelBuffer` is an immutable,
/// reference-counted Core Foundation object; producers hand it over
/// at yield time and never mutate it afterward. Downstream consumers
/// (scaler, writer) treat it as read-only, so cross-isolation sharing
/// is safe without copying.
public struct VideoFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let hostTime: Double
    public let isIdle: Bool

    public init(pixelBuffer: CVPixelBuffer, hostTime: Double, isIdle: Bool = false) {
        self.pixelBuffer = pixelBuffer
        self.hostTime = hostTime
        self.isIdle = isIdle
    }
}

/// One audio buffer: the sample plus host seconds and format facts.
/// The writer records buffers verbatim; conversion happens at the
/// source boundary, explicitly.
///
/// `@unchecked Sendable` ownership: `CMSampleBuffer` is immutable and
/// reference-counted; the producer yields it once and never mutates
/// it. The retimer/writer only read from it, so crossing isolation
/// boundaries is safe.
public struct AudioFrame: @unchecked Sendable {
    public let sampleBuffer: CMSampleBuffer
    public let hostTime: Double
    public let sampleRate: Double
    public let channels: Int

    public init(sampleBuffer: CMSampleBuffer, hostTime: Double, sampleRate: Double, channels: Int) {
        self.sampleBuffer = sampleBuffer
        self.hostTime = hostTime
        self.sampleRate = sampleRate
        self.channels = channels
    }
}

/// Audio format change (USB device unplug/replug mid-recording): the
/// service finalizes the current segment and starts a new one, so no
/// discontinuity or drift enters the output timeline.
public struct AudioFormatChange: Sendable, Equatable {
    public let hostTime: Double
    public let sampleRate: Double
    public let channels: Int

    public init(hostTime: Double, sampleRate: Double, channels: Int) {
        self.hostTime = hostTime
        self.sampleRate = sampleRate
        self.channels = channels
    }
}

/// Screen source seam: cursor-free pixels plus an idle flag. Live
/// sources run SCStream with `showsCursor = false`; tests inject
/// deterministic frame pumps.
public protocol ScreenSource: Sendable {
    var frames: AsyncStream<VideoFrame> { get }
    func start() async throws
    func stop() async
}

/// Bounded buffering for media handoff streams (plan §5.5: media
/// streams are never unbounded). Newest-wins keeps the freshest
/// samples when a consumer stalls; loss under sustained backpressure
/// is owned and counted by the downstream `BoundedFrameQueue`s.
public enum MediaStreamPolicy {
    /// Screen video: roughly half a second at 30 fps.
    public static let screenFrames: AsyncStream<VideoFrame>.Continuation.BufferingPolicy =
        .bufferingNewest(16)
    /// Camera video: roughly a quarter second.
    public static let cameraFrames: AsyncStream<VideoFrame>.Continuation.BufferingPolicy =
        .bufferingNewest(8)
    /// Microphone/system-audio buffers (~21 ms each): ~1.4 s.
    public static let audioFrames: AsyncStream<AudioFrame>.Continuation.BufferingPolicy =
        .bufferingNewest(64)
    /// Audio format-change notifications.
    public static let formatChanges: AsyncStream<AudioFormatChange>.Continuation.BufferingPolicy =
        .bufferingNewest(4)
}

/// Audio source seam (mic or system). `formatChanges` reports device
/// changes; the service segments retained tracks on each one.
public protocol AudioSource: Sendable {
    var frames: AsyncStream<AudioFrame> { get }
    var formatChanges: AsyncStream<AudioFormatChange> { get }
    func start() async throws
    func stop() async
}

/// Camera source seam: full-frame pixels on the shared host clock.
public protocol CameraSource: Sendable {
    var frames: AsyncStream<VideoFrame> { get }
    func start() async throws
    func stop() async
}

/// Input-event source seam (clicks, keys, cursor moves). Observation
/// runs only while the service consumes it; the platform adapter
/// honors Secure Event Input and permission loss internally.
public protocol InputEventSource: Sendable {
    var events: AsyncStream<ObservedInputEvent> { get }
    func start() async throws
    func stop() async
}

/// Bounded FIFO with measured overflow: pushes beyond capacity drop
/// the oldest item and bump `dropped`. The service drains one queue
/// per source, so a slow writer cannot grow memory without bound.
public actor BoundedFrameQueue<Element: Sendable> {
    private var items: [Element] = []
    private let capacity: Int
    public private(set) var dropped: Int = 0
    public private(set) var pushed: Int = 0

    public init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    public func push(_ element: Element) {
        pushed += 1
        if items.count >= capacity {
            items.removeFirst()
            dropped += 1
        }
        items.append(element)
    }

    public func pop() -> Element? {
        guard !items.isEmpty else {
            return nil
        }
        return items.removeFirst()
    }

    public var count: Int {
        items.count
    }

    public var isEmpty: Bool {
        items.isEmpty
    }
}
