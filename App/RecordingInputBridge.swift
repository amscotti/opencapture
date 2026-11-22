import Foundation
import OCCore
import OCPlatform
import OCRecording

/// Adapts the platform input observer to the engine's event source
/// seam. Observation starts when the service starts and stops when
/// it stops — countdown, pause, and idle never observe. Keystroke
/// filtering and HUD callbacks are owned by `RecordingService`.
final class RecordingInputBridge: InputEventSource, Sendable {
    let events: AsyncStream<ObservedInputEvent>

    private let observer = GlobalInputObserver()
    private let continuation: AsyncStream<ObservedInputEvent>.Continuation?

    init() {
        var box: AsyncStream<ObservedInputEvent>.Continuation?
        events = AsyncStream { box = $0 }
        continuation = box
    }

    func start() async throws {
        let continuation = continuation
        await observer.start { event in
            continuation?.yield(event)
        }
    }

    func stop() async {
        await observer.stop()
        continuation?.finish()
    }
}
