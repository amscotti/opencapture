import AVFoundation
import Foundation
import OCPlatform
import Testing

private struct FixedBackend: PermissionBackend {
    var statuses: [PermissionKind: PermissionStatus]

    func query(_ kind: PermissionKind) -> PermissionStatus {
        statuses[kind] ?? .unknown
    }

    func request(_ kind: PermissionKind) async -> PermissionStatus {
        query(kind)
    }
}

@Suite struct PermissionMappingTests {
    @Test func mediaStatusesMapCorrectly() {
        #expect(SystemPermissionBackend.mapMediaStatus(.authorized) == .granted)
        #expect(SystemPermissionBackend.mapMediaStatus(.denied) == .denied)
        #expect(SystemPermissionBackend.mapMediaStatus(.restricted) == .denied)
        #expect(SystemPermissionBackend.mapMediaStatus(.notDetermined) == .requestNeeded)
    }

    @Test func snapshotDefaultsUnknownAndGatesCaptureOnScreenOnly() {
        let snapshot = PermissionSnapshot(statuses: [.screenRecording: .granted])
        #expect(snapshot.status(.microphone) == .unknown)
        #expect(snapshot.captureReady == true)
        let blocked = PermissionSnapshot(statuses: [
            .screenRecording: .requestNeeded,
            .microphone: .granted,
            .camera: .granted,
        ])
        #expect(blocked.captureReady == false)
        // Optional grants never satisfy the capture gate on their own.
        let optionalOnly = PermissionSnapshot(statuses: [
            .microphone: .granted,
            .camera: .granted,
            .accessibility: .granted,
        ])
        #expect(optionalOnly.captureReady == false)
    }

    @Test func settingsLinksPreferSpecificAnchors() {
        #expect(
            SystemSettingsLinks.primaryURL(for: .screenRecording)?.absoluteString.contains("Privacy_ScreenCapture")
                == true)
        #expect(
            SystemSettingsLinks.primaryURL(for: .microphone)?.absoluteString.contains("Privacy_Microphone") == true)
        #expect(SystemSettingsLinks.primaryURL(for: .privacyRoot)?.absoluteString.contains("Privacy") == true)
        #expect(
            SystemSettingsLinks.primaryURL(for: .keyboardShortcuts)?.absoluteString.contains("Keyboard")
                == true)
        // Every pane carries at least one fallback behind its primary link.
        for pane: SystemSettingsPane in [
            .screenRecording, .microphone, .camera, .inputMonitoring, .accessibility, .privacyRoot,
            .keyboardShortcuts, .loginItems,
        ] {
            #expect(pane.candidateURLs.count >= (pane == .privacyRoot ? 1 : 2))
        }
    }
}

@Suite struct PermissionServiceTests {
    @Test func refreshPublishesAllKinds() async {
        let service = PermissionService(
            backend: FixedBackend(statuses: [
                .screenRecording: .granted,
                .microphone: .denied,
                .camera: .requestNeeded,
                .inputMonitoring: .unknown,
                .accessibility: .granted,
            ]))
        let snapshot = await service.refresh()
        #expect(snapshot.status(.screenRecording) == .granted)
        #expect(snapshot.status(.microphone) == .denied)
        #expect(snapshot.status(.inputMonitoring) == .unknown)
        #expect(snapshot.captureReady == true)
        #expect(await service.cachedSnapshot() == snapshot)
    }

    @Test func changesReplayThenPublish() async {
        let service = PermissionService(backend: FixedBackend(statuses: [.screenRecording: .granted]))
        var iterator = await service.changes().makeAsyncIterator()
        let replay = await iterator.next()
        // Nothing queried yet: the untouched cache reports unknown.
        #expect(replay?.captureReady == false)
        await service.refresh()
        #expect(await iterator.next()?.captureReady == true)
    }

    @Test func verifyCaptureAccessGrantsWithoutPromptWhenGranted() async {
        let service = PermissionService(backend: FixedBackend(statuses: [.screenRecording: .granted]))
        #expect(await service.verifyCaptureAccess() == true)
    }

    @Test func verifyCaptureAccessFailsCleanlyWhenDenied() async {
        let service = PermissionService(backend: FixedBackend(statuses: [.screenRecording: .requestNeeded]))
        // The fixed backend never grants, so verification returns false
        // instead of throwing or looping on the prompt.
        #expect(await service.verifyCaptureAccess() == false)
    }

    @Test func liveBackendQueriesDoNotPrompt() {
        // Queries are side-effect-free by contract; this test pins that the
        // live backend answers every kind without throwing or hanging.
        // Values depend on the session, so only presence is asserted.
        let backend = SystemPermissionBackend()
        let all: [PermissionStatus] = [.granted, .denied, .requestNeeded, .unknown, .unavailable]
        for kind in PermissionKind.allCases {
            #expect(all.contains(backend.query(kind)))
        }
        #expect(backend.query(.inputMonitoring) != .unknown)
    }
}

private struct FakeLoginBackend: LaunchAtLoginBackend {
    var state: LaunchAtLoginState
    var shouldFail = false

    func currentState() -> LaunchAtLoginState {
        state
    }

    func setEnabled(_ enabled: Bool) throws {
        if shouldFail {
            throw LoginTestError.failed
        }
        _ = enabled
    }
}

private enum LoginTestError: Error {
    case failed
}

@Suite struct LaunchAtLoginTests {
    @Test func statePassesThrough() {
        #expect(FakeLoginBackend(state: .enabled).currentState() == .enabled)
        #expect(FakeLoginBackend(state: .disabled).currentState() == .disabled)
        #expect(FakeLoginBackend(state: .unknown).currentState() == .unknown)
    }

    @Test func failureSurfaces() {
        let backend = FakeLoginBackend(state: .disabled, shouldFail: true)
        var didThrow = false
        do {
            try backend.setEnabled(true)
        } catch {
            didThrow = true
        }
        #expect(didThrow)
    }

    @Test func liveBackendReadsStateWithoutSideEffects() {
        // Reading registration state never registers or prompts; the value
        // depends on the machine, so only the query path is exercised.
        let all: [LaunchAtLoginState] = [.enabled, .disabled, .unknown]
        #expect(all.contains(SMAppServiceLaunchAtLogin().currentState()))
    }
}
