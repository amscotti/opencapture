import AVFoundation
import ApplicationServices
import CoreGraphics
import Foundation

/// A system permission OpenCapture may need. Screen recording gates screen
/// capture paths; microphone/camera gate optional recording features; input
/// monitoring and accessibility gate optional observation and automation.
public enum PermissionKind: String, Sendable, CaseIterable, Codable {
    case screenRecording
    case microphone
    case camera
    case inputMonitoring
    case accessibility
}

/// Observable permission state. Only states the platform can actually
/// report are modeled: there is no invented re-consent or expiry state.
public enum PermissionStatus: String, Sendable, Equatable, Codable {
    /// The capability is granted and usable.
    case granted
    /// The user denied it, or the platform restricts it.
    case denied
    /// Not granted; requesting may prompt the user. For screen recording
    /// this also covers denied, because preflight cannot distinguish
    /// never-requested from denied.
    case requestNeeded
    /// No query API exists; the state is learned at point of use.
    case unknown
    /// The capability cannot exist on this hardware or OS.
    case unavailable
}

/// One permission snapshot across all kinds.
public struct PermissionSnapshot: Sendable, Equatable {
    public let statuses: [PermissionKind: PermissionStatus]
    public let checkedAt: Date

    public init(statuses: [PermissionKind: PermissionStatus], checkedAt: Date = Date()) {
        self.statuses = statuses
        self.checkedAt = checkedAt
    }

    public func status(_ kind: PermissionKind) -> PermissionStatus {
        statuses[kind] ?? .unknown
    }

    /// True when every required capture permission is granted. Optional
    /// kinds (microphone, camera, input monitoring, accessibility) never
    /// block this verdict.
    public var captureReady: Bool {
        status(.screenRecording) == .granted
    }
}

/// Query/request seam. Requests may present system UI; queries never do.
public protocol PermissionBackend: Sendable {
    func query(_ kind: PermissionKind) -> PermissionStatus
    func request(_ kind: PermissionKind) async -> PermissionStatus
}

/// Live backend over CoreGraphics, AVFoundation, and ApplicationServices.
public struct SystemPermissionBackend: PermissionBackend {
    public init() {}

    public func query(_ kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .screenRecording:
            // Preflight reports usability only; false covers both
            // never-requested and denied.
            return CGPreflightScreenCaptureAccess() ? .granted : .requestNeeded
        case .microphone:
            return Self.mapMediaStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera:
            return Self.mapMediaStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .requestNeeded
        case .inputMonitoring:
            // No query API exists without attempting observation; the
            // request path probes with a momentary event tap.
            return .unknown
        }
    }

    public func request(_ kind: PermissionKind) async -> PermissionStatus {
        switch kind {
        case .screenRecording:
            // May post the system prompt; the actual grant completes in
            // System Settings and is picked up by re-checks.
            _ = CGRequestScreenCaptureAccess()
            return query(.screenRecording)
        case .microphone:
            await AVCaptureDevice.requestAccess(for: .audio)
            return query(.microphone)
        case .camera:
            await AVCaptureDevice.requestAccess(for: .video)
            return query(.camera)
        case .accessibility:
            // The prompt key's documented value. The extern CFStringRef cannot
            // be referenced from Swift 6 strict-concurrency code, so the
            // literal — pinned by SDK headers — is used instead.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return query(.accessibility)
        case .inputMonitoring:
            return probeEventTapAccess()
        }
    }

    /// Momentary event-tap creation probe. A created tap proves observation
    /// access; nil means access is missing or unavailable, reported as
    /// request-needed rather than an asserted denial.
    public func probeEventTapAccess() -> PermissionStatus {
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: { _, _, _, _ in nil }, userInfo: nil)
        return tap == nil ? .requestNeeded : .granted
    }

    public static func mapMediaStatus(_ status: AVAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            return .requestNeeded
        @unknown default:
            return .unknown
        }
    }
}

/// Aggregates permission state, request paths, and change notifications.
/// Cached statuses are hints for UI; every capture entry point re-verifies
/// through `verifyCaptureAccess()`, and actual platform failure always
/// overrides the cache.
public actor PermissionService {
    private let backend: any PermissionBackend
    private var cached: PermissionSnapshot
    private var continuations: [UUID: AsyncStream<PermissionSnapshot>.Continuation] = [:]

    public init(backend: any PermissionBackend) {
        self.backend = backend
        self.cached = PermissionSnapshot(statuses: [:], checkedAt: .distantPast)
    }

    /// Last snapshot without re-querying.
    public func cachedSnapshot() -> PermissionSnapshot {
        cached
    }

    /// Re-queries every kind, publishes, and returns the result.
    @discardableResult
    public func refresh() async -> PermissionSnapshot {
        var statuses: [PermissionKind: PermissionStatus] = [:]
        for kind in PermissionKind.allCases {
            statuses[kind] = backend.query(kind)
        }
        return publish(PermissionSnapshot(statuses: statuses))
    }

    /// Requests one permission (may present system UI), then refreshes.
    @discardableResult
    public func request(_ kind: PermissionKind) async -> PermissionSnapshot {
        _ = await backend.request(kind)
        return await refresh()
    }

    /// Fresh screen-recording verdict for capture entry points. Prompts at
    /// most once per call and never crashes on denial.
    public func verifyCaptureAccess() async -> Bool {
        if backend.query(.screenRecording) == .granted {
            return true
        }
        _ = await backend.request(.screenRecording)
        return backend.query(.screenRecording) == .granted
    }

    /// Subscribes to snapshots. Replays the cached snapshot first, then
    /// each refresh. Buffering keeps only the newest value per subscriber.
    public func changes() -> AsyncStream<PermissionSnapshot> {
        let current = cached
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.yield(current)
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubscriber(id) }
            }
        }
    }

    private func publish(_ snapshot: PermissionSnapshot) -> PermissionSnapshot {
        cached = snapshot
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
        return snapshot
    }

    private func removeSubscriber(_ id: UUID) {
        continuations[id] = nil
    }
}
