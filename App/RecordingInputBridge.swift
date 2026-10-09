import Foundation
import OCCore
import OCPlatform
import OCRecording

/// Adapts the platform input observer to the engine's event source
/// seam. Observation starts when the service starts and stops when
/// it stops — countdown, pause, and idle never observe. Key chords
/// fan out to the HUD through `onKeyChord` while the service
/// filters the same events into the journal.
final class RecordingInputBridge: InputEventSource, Sendable {
    let events: AsyncStream<ObservedInputEvent>

    private let observer = GlobalInputObserver()
    private let continuation: AsyncStream<ObservedInputEvent>.Continuation?
    private let onKeyChord: (@Sendable (String) -> Void)?

    init(onKeyChord: (@Sendable (String) -> Void)? = nil) {
        self.onKeyChord = onKeyChord
        var box: AsyncStream<ObservedInputEvent>.Continuation?
        events = AsyncStream { box = $0 }
        continuation = box
    }

    func start() async throws {
        let continuation = continuation
        let onKeyChord = onKeyChord
        await observer.start { event in
            if case .key(let label, _) = event.kind {
                onKeyChord?(label)
            }
            continuation?.yield(event)
        }
    }

    func stop() async {
        await observer.stop()
        continuation?.finish()
    }
}
