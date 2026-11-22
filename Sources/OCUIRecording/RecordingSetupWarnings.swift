import Foundation
import OCCore
import OCSettings

/// One setup warning. Blocking warnings disable Start; advisory
/// warnings inform and let the recording continue degraded.
public struct RecordingSetupWarning: Sendable, Hashable, Equatable {
    public enum Severity: Sendable, Hashable, Equatable {
        case blocking
        case advisory
    }

    public enum Kind: Sendable, Hashable, Equatable {
        case screenPermissionDenied
        case screenPermissionNeeded
        case micPermissionDenied
        case cameraPermissionDenied
        case inputMonitoringDenied
        case micDeviceFallback(name: String)
        case cameraDeviceFallback(name: String)
        case presetUnsupported(fallback: RecordingQualityPreset?)
        case codecUnsupported(fallback: RecordingVideoCodec?)
        case gifDropsAudio
        case fullKeysPassword
        case focusStaysOn
        case storageLow
    }

    public var kind: Kind
    public var severity: Severity

    public init(kind: Kind, severity: Severity) {
        self.kind = kind
        self.severity = severity
    }
}

/// Everything warning evaluation needs: the user's setup plus the
/// live permission/device/capability/storage context.
public struct RecordingSetupSnapshot: Sendable, Hashable, Equatable {
    public var selection: RecordingSetupSelection
    public var permissions: RecordingPermissions
    public var microphones: [RecordingDeviceOption]
    public var cameras: [RecordingDeviceOption]
    public var capability: RecordingSetupCapability
    public var freeBytes: Int64?

    public init(
        selection: RecordingSetupSelection = RecordingSetupSelection(),
        permissions: RecordingPermissions = RecordingPermissions(),
        microphones: [RecordingDeviceOption] = [],
        cameras: [RecordingDeviceOption] = [],
        capability: RecordingSetupCapability = RecordingSetupCapability(),
        freeBytes: Int64? = nil
    ) {
        self.selection = selection
        self.permissions = permissions
        self.microphones = microphones
        self.cameras = cameras
        self.capability = capability
        self.freeBytes = freeBytes
    }
}

/// Pure warning evaluation for recording setup, so every Start
/// gate is testable without a window.
public enum RecordingSetupWarnings {
    /// Free bytes below which setup warns about storage (500 MB).
    public static let lowStorageThreshold: Int64 = 500 * 1024 * 1024

    public static func evaluate(_ snapshot: RecordingSetupSnapshot) -> [RecordingSetupWarning] {
        permissionWarnings(snapshot)
            + deviceWarnings(snapshot)
            + capabilityWarnings(snapshot)
            + advisoryWarnings(snapshot)
    }

    private static func permissionWarnings(
        _ snapshot: RecordingSetupSnapshot
    ) -> [RecordingSetupWarning] {
        var warnings: [RecordingSetupWarning] = []
        switch snapshot.permissions.screen {
        case .denied:
            warnings.append(.init(kind: .screenPermissionDenied, severity: .blocking))
        case .notDetermined:
            warnings.append(.init(kind: .screenPermissionNeeded, severity: .advisory))
        case .granted:
            break
        }
        if snapshot.selection.micEnabled, snapshot.permissions.microphone == .denied {
            warnings.append(.init(kind: .micPermissionDenied, severity: .blocking))
        }
        if snapshot.selection.cameraEnabled, snapshot.permissions.camera == .denied {
            warnings.append(.init(kind: .cameraPermissionDenied, severity: .blocking))
        }
        if snapshot.selection.needsInputMonitoring,
            snapshot.permissions.inputMonitoring == .denied
        {
            warnings.append(.init(kind: .inputMonitoringDenied, severity: .advisory))
        }
        return warnings
    }

    private static func deviceWarnings(_ snapshot: RecordingSetupSnapshot) -> [RecordingSetupWarning] {
        micFallbackWarning(snapshot) + cameraFallbackWarning(snapshot)
    }

    private static func micFallbackWarning(
        _ snapshot: RecordingSetupSnapshot
    ) -> [RecordingSetupWarning] {
        guard snapshot.selection.micEnabled, let uid = snapshot.selection.micUID,
            !snapshot.microphones.contains(where: { $0.uid == uid })
        else {
            return []
        }
        let fallback = defaultDeviceName(snapshot.microphones)
        return [.init(kind: .micDeviceFallback(name: fallback), severity: .advisory)]
    }

    private static func cameraFallbackWarning(
        _ snapshot: RecordingSetupSnapshot
    ) -> [RecordingSetupWarning] {
        guard snapshot.selection.cameraEnabled, let uid = snapshot.selection.cameraUID,
            !snapshot.cameras.contains(where: { $0.uid == uid })
        else {
            return []
        }
        let fallback = defaultDeviceName(snapshot.cameras)
        return [.init(kind: .cameraDeviceFallback(name: fallback), severity: .advisory)]
    }

    private static func defaultDeviceName(_ devices: [RecordingDeviceOption]) -> String {
        devices.first(where: { $0.isSystemDefault })?.displayName
            ?? devices.first?.displayName ?? ""
    }

    private static func capabilityWarnings(
        _ snapshot: RecordingSetupSnapshot
    ) -> [RecordingSetupWarning] {
        var warnings: [RecordingSetupWarning] = []
        if !snapshot.capability.presetSupported {
            warnings.append(
                .init(
                    kind: .presetUnsupported(fallback: snapshot.capability.fallbackPreset),
                    severity: .blocking))
        }
        if !snapshot.selection.gifFlavor, !snapshot.capability.codecSupported {
            warnings.append(
                .init(
                    kind: .codecUnsupported(fallback: snapshot.capability.fallbackCodec),
                    severity: .blocking))
        }
        if snapshot.selection.gifFlavor,
            snapshot.selection.micEnabled || snapshot.selection.systemAudioEnabled
        {
            warnings.append(.init(kind: .gifDropsAudio, severity: .advisory))
        }
        return warnings
    }

    private static func advisoryWarnings(
        _ snapshot: RecordingSetupSnapshot
    ) -> [RecordingSetupWarning] {
        var warnings: [RecordingSetupWarning] = []
        if snapshot.selection.keyDisplayEnabled, snapshot.selection.keyDisplayMode == .allKeys {
            warnings.append(.init(kind: .fullKeysPassword, severity: .advisory))
        }
        if snapshot.selection.focusShortcutName != nil,
            snapshot.selection.focusExitShortcutName == nil
        {
            warnings.append(.init(kind: .focusStaysOn, severity: .advisory))
        }
        if let freeBytes = snapshot.freeBytes, freeBytes < lowStorageThreshold {
            warnings.append(.init(kind: .storageLow, severity: .advisory))
        }
        return warnings
    }
}
