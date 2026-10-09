import Foundation
import OCCore
import OCRecording
import TestSupport
import Testing

private actor SuspendedScreenSource: ScreenSource {
    nonisolated let frames: AsyncStream<VideoFrame> = AsyncStream { _ in }
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var starts = 0
    private(set) var stops = 0

    func start() async throws {
        starts += 1
        await withCheckedContinuation { continuation = $0 }
    }

    func stop() async { stops += 1 }

    func releaseStart() {
        continuation?.resume()
        continuation = nil
    }
}

@Suite struct RecordingStartCancellationTests {
    @Test func discardingDuringSourceStartupCannotCreateAHeadlessRecording() async throws {
        let root = try makeTemporaryTestDirectory(prefix: "recording-start")
        defer { removeTemporaryTestDirectory(root) }
        let source = SuspendedScreenSource()
        let service = RecordingService(
            config: RecordingConfig(target: .display(displayID: 1)), geometry: OutputGeometry(), screen: source,
            stagingRoot: root.appendingPathComponent("staging"), retainedRoot: root.appendingPathComponent("sources"))
        let start = Task { try await service.start() }
        for _ in 0..<200 where await source.starts == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await source.starts == 1)
        await service.discard()
        await source.releaseStart()
        do {
            try await start.value
            Issue.record("REC-10: a superseded startup must not report recording success")
        } catch let error as OCError {
            #expect(error.code == .recordingCancelled)
        }
        #expect(await service.phase == .idle)
        #expect(await source.stops > 0)
        #expect(
            (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("staging").path))?.isEmpty
                != false)
    }
}
