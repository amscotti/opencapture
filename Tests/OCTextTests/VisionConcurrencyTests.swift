import Foundation
import Testing

@testable import OCText

@Suite struct VisionConcurrencyTests {
    @Test(.timeLimit(.minutes(1))) func concurrentTextAndHighlighterRequestsComplete() async throws {
        let image = try #require(VisionTextBoundsTests.textImage())
        let successes = try await withThrowingTaskGroup(of: Bool.self) { group in
            for index in 0..<8 {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        return try await !VisionTextRecognizer(languages: ["en-US"]).recognize(image).isEmpty
                    }
                    return try await !VisionTextBoundsProvider().detectBounds(in: image, sourceRevision: UInt64(index))
                        .bounds.isEmpty
                }
            }
            var count = 0
            for try await success in group where success { count += 1 }
            return count
        }
        #expect(successes == 8, "OCR-02/ANN-05: a shared Vision boundary must complete mixed concurrent requests")
    }

    @Test @MainActor func blockingVisionWorkDoesNotExecuteOnTheMainThread() async throws {
        let onMain = try await VisionOperationQueue.perform { Thread.isMainThread }
        #expect(!onMain)
    }

    @Test(.timeLimit(.minutes(1))) func metadataProbeDoesNotStallBehindOCRQueue() async throws {
        let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
        let releaseOCR = DispatchSemaphore(value: 0)
        let ocrTask = Task.detached {
            try await VisionOperationQueue.perform {
                startedContinuation.yield()
                startedContinuation.finish()
                releaseOCR.wait()
            }
        }
        for await _ in startedStream {}
        var released = false
        defer {
            if !released { releaseOCR.signal() }
        }
        let languages = try VisionCapabilities.supportedRecognitionLanguages()
        #expect(!languages.isEmpty)
        released = true
        releaseOCR.signal()
        try await ocrTask.value
    }
}
