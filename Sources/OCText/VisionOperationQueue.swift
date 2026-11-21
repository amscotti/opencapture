import Foundation
import OCCore

/// Vision's synchronous detector calls must not occupy Swift's cooperative
/// executor or overlap unbounded work in its shared detector pool (OCR-01/02,
/// ANN-05). Requests and observations stay inside this framework boundary.
enum VisionOperationQueue {
    private static let queue = DispatchQueue(label: "com.opencapture.vision", qos: .userInitiated)
    private static let metadataQueue = DispatchQueue(
        label: "com.opencapture.vision.metadata", qos: .userInitiated)
    private static let slots = VisionSlots()

    static func perform<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        guard slots.reserve() else {
            throw OCError(code: .textRecognitionUnavailable, recovery: .retry, details: ["reason": "vision-queue-full"])
        }
        let cancellation = VisionCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    defer { slots.release() }
                    do {
                        if cancellation.isCancelled { throw CancellationError() }
                        let value = try operation()
                        if cancellation.isCancelled { throw CancellationError() }
                        continuation.resume(returning: value)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    /// Metadata probes run on a dedicated non-blocking metadata queue
    /// so they never stall behind active OCR/highlight jobs.
    static func metadata<Value>(_ operation: () throws -> Value) rethrows -> Value {
        try metadataQueue.sync(execute: operation)
    }
}

/// All mutable admission state is guarded by this lock; at most 128 queued
/// and active jobs retain input images, and only one executes at a time.
private final class VisionSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func reserve() -> Bool {
        lock.withLock {
            guard count < 128 else { return false }
            count += 1
            return true
        }
    }
    func release() { lock.withLock { count -= 1 } }
}

/// The caller and Vision queue use this flag from different executors;
/// every read/write is lock-protected and the job resumes exactly once.
private final class VisionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
