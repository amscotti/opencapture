import Foundation

/// Stable, localizable-error foundation for every module.
///
/// An `OCError` carries a stable machine-readable code, an optional recovery
/// identifier, and safe diagnostic values. It never carries user-facing prose
/// (presentation maps codes to catalog strings) or captured payload data.
public struct OCError: Error, Sendable, Equatable, CustomStringConvertible {

    /// Stable error codes. Raw values are part of the test contract.
    public enum Code: String, Sendable {
        case fileStageFailed = "OC-FILE-001"
        case fileCommitFailed = "OC-FILE-002"
        case fileNotFound = "OC-FILE-003"
        case invalidGeometry = "OC-GEOM-001"
        case invalidSelection = "OC-GEOM-002"
        case displayUnavailable = "OC-DISP-001"
        case internalInvariant = "OC-CORE-001"
        case launchAtLoginFailed = "OC-PLAT-001"
        case clipboardFailed = "OC-PLAT-002"
        case soundFailed = "OC-PLAT-003"
        case captureFailed = "OC-CAP-001"
        case capturePermissionDenied = "OC-CAP-002"
        case captureTargetGone = "OC-CAP-003"
        case captureCancelled = "OC-CAP-004"
        case encodeFailed = "OC-EXP-001"
        case encoderUnavailable = "OC-EXP-002"
        case namingFailed = "OC-EXP-003"
        case outputFailed = "OC-EXP-004"
        case sessionBusy = "OC-APP-001"
        case noRecentCapture = "OC-APP-002"
        case noStoredArea = "OC-APP-003"
        case annotationInvalid = "OC-ANN-001"
        case projectCorrupt = "OC-ANN-002"
        case projectUnsupportedVersion = "OC-ANN-003"
        case textRecognitionUnavailable = "OC-TXT-001"
        case textRecognitionFailed = "OC-TXT-002"
        case textLanguageUnsupported = "OC-TXT-003"
        case scrollNoOverlap = "OC-SCR-001"
        case scrollBoundsExceeded = "OC-SCR-002"
        case scrollDriverUnavailable = "OC-SCR-003"
        case scrollSeamMismatch = "OC-SCR-004"
        case scrollNoProgress = "OC-SCR-005"
        case environmentUnsupported = "OC-ENV-001"
        case environmentRestoreSkipped = "OC-ENV-002"
        case historyDisabled = "OC-HIST-001"
        case historyKindUnavailable = "OC-HIST-002"
        case historyCorrupt = "OC-HIST-003"
        case historyNotFound = "OC-HIST-004"
        case historyAssetTooLarge = "OC-HIST-005"
        case pinFailed = "OC-PIN-001"
        case pinAssetMissing = "OC-PIN-002"
        case printFailed = "OC-PLAT-004"
        case shareFailed = "OC-PLAT-005"
        case urlCommandInvalid = "OC-URL-001"
        case urlCommandUnavailable = "OC-URL-002"
        case urlCommandsDisabled = "OC-URL-003"
        case recordingFailed = "OC-REC-001"
        case recordingPermissionDenied = "OC-REC-002"
        case recordingTargetGone = "OC-REC-003"
        case recordingCancelled = "OC-REC-004"
        case recordingFinalizeFailed = "OC-REC-005"
        case recordingUnsupportedConfig = "OC-REC-006"
        case recordingDeviceUnavailable = "OC-REC-007"
        case recordingSourceIncomplete = "OC-REC-008"
        case trimFailed = "OC-REC-009"
        case focusBridgeFailed = "OC-REC-010"
        case studioRenderFailed = "OC-STU-001"
        case studioExportCancelled = "OC-STU-002"
        case studioSourceMissing = "OC-STU-003"
        case studioUnsupportedVersion = "OC-STU-004"
        case studioExportFailed = "OC-STU-005"
    }

    /// Recovery affordances the UI layer may offer for this error.
    public enum Recovery: String, Sendable {
        case retry
        case chooseDifferentLocation
        case openSettings
        case reportIssue
    }

    public let code: Code
    public let recovery: Recovery?
    /// Safe diagnostics only: identifiers, counts, timings. No payload data.
    public let details: [String: String]

    public init(code: Code, recovery: Recovery? = nil, details: [String: String] = [:]) {
        self.code = code
        self.recovery = recovery
        self.details = details
    }

    /// Stable identifier, not prose. Tests assert on this value.
    public var description: String {
        code.rawValue
    }
}
