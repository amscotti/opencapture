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
    public init() {}

    public func currentState() -> LaunchAtLoginState {
        switch SMAppService.mainApp.status {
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
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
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
