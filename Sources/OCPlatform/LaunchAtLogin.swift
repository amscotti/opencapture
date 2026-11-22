import Foundation
import OCCore
import ServiceManagement

/// Launch-at-login state. `unknown` covers pending user approval and any
/// future status the OS adds.
public enum LaunchAtLoginState: String, Sendable, Equatable {
    case enabled
    case disabled
    case unknown
}

/// Launch-at-login seam. No helper apps: the main app registers itself via
/// `SMAppService`.
public protocol LaunchAtLoginBackend: Sendable {
    func currentState() -> LaunchAtLoginState
    func setEnabled(_ enabled: Bool) throws
}

/// Live backend over `SMAppService.mainApp`.
public struct SMAppServiceLaunchAtLogin: LaunchAtLoginBackend {
    private let readStatus: @Sendable () -> SMAppService.Status
    private let performRegister: @Sendable () throws -> Void
    private let performUnregister: @Sendable () throws -> Void

    public init() {
        self.init(
            readStatus: { SMAppService.mainApp.status },
            performRegister: { try SMAppService.mainApp.register() },
            performUnregister: { try SMAppService.mainApp.unregister() }
        )
    }

    init(
        readStatus: @escaping @Sendable () -> SMAppService.Status,
        performRegister: @escaping @Sendable () throws -> Void,
        performUnregister: @escaping @Sendable () throws -> Void
    ) {
        self.readStatus = readStatus
        self.performRegister = performRegister
        self.performUnregister = performUnregister
    }

    public func currentState() -> LaunchAtLoginState {
        Self.mapStatus(readStatus())
    }

    static func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginState {
        switch status {
        case .enabled:
            return .enabled
        case .notRegistered, .notFound:
            return .disabled
        case .requiresApproval:
            return .unknown
        @unknown default:
            return .unknown
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        do {
            if enabled {
                try performRegister()
            } else {
                try performUnregister()
            }
        } catch {
            throw OCError(
                code: .launchAtLoginFailed,
                recovery: .openSettings,
                details: ["underlying": String(describing: error)]
            )
        }
    }
}
