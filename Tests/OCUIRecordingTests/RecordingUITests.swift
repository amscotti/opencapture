import Foundation
import Testing

@testable import OCCore
@testable import OCRecording
@testable import OCSettings
@testable import OCUIRecording

private func selection() -> RecordingSetupSelection {
    RecordingSetupSelection()
}

private func granted() -> RecordingPermissions {
    RecordingPermissions(screen: .granted, microphone: .granted, camera: .granted, inputMonitoring: .granted)
}

@Suite struct RecordingSetupWarningTests {
    @Test func cleanSetupHasNoWarnings() {
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: 10 * 1024 * 1024 * 1024))
        #expect(warnings.isEmpty)
    }

    @Test func deniedScreenBlocksStart() {
        var permissions = granted()
        permissions.screen = .denied
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings == [.init(kind: .screenPermissionDenied, severity: .blocking)])
    }

    @Test func undeterminedScreenIsAdvisory() {
        var permissions = granted()
        permissions.screen = .notDetermined
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings == [.init(kind: .screenPermissionNeeded, severity: .advisory)])
    }

    @Test func deniedMicBlocksOnlyWhenMicEnabled() {
        var permissions = granted()
        permissions.microphone = .denied
        let off = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(!off.contains(where: { $0.kind == .micPermissionDenied }))
        var enabled = selection()
        enabled.micEnabled = true
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: enabled,
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .micPermissionDenied, severity: .blocking)))
    }

    @Test func deniedCameraBlocksOnlyWhenCameraEnabled() {
        var permissions = granted()
        permissions.camera = .denied
        var enabled = selection()
        enabled.cameraEnabled = true
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: enabled,
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .cameraPermissionDenied, severity: .blocking)))
    }

    @Test func deniedInputMonitoringIsAdvisoryWhenOverlaysNeedIt() {
        var permissions = granted()
        permissions.inputMonitoring = .denied
        // Default selection shows the cursor: monitoring matters.
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .inputMonitoringDenied, severity: .advisory)))
        // No overlay needs it: no warning.
        var bare = selection()
        bare.cursorMode = .hide
        bare.clickEnabled = false
        bare.keyDisplayEnabled = false
        let quiet = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: bare,
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(!quiet.contains(where: { $0.kind == .inputMonitoringDenied }))
    }

    @Test func missingMicFallsBackToDefault() {
        var enabled = selection()
        enabled.micEnabled = true
        enabled.micUID = "gone"
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: enabled,
                permissions: granted(),
                microphones: [
                    RecordingDeviceOption(uid: "a", displayName: "USB Mic"),
                    RecordingDeviceOption(uid: "b", displayName: "Built-in", isSystemDefault: true),
                ],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .micDeviceFallback(name: "Built-in"), severity: .advisory)))
    }

    @Test func unsupportedPresetRequiresAnExplicitAlternative() {
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(
                    presetSupported: false, fallbackPreset: .balanced1080p30),
                freeBytes: nil))
        #expect(
            warnings.contains(
                .init(kind: .presetUnsupported(fallback: .balanced1080p30), severity: .blocking)))
    }

    @Test func gifDropsAudioWarning() {
        var gif = selection()
        gif.gifFlavor = true
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: gif,
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        // System audio is on by default: the GIF stays silent.
        #expect(warnings.contains(.init(kind: .gifDropsAudio, severity: .advisory)))
    }

    @Test func fullKeysWarnsAboutPasswords() {
        var keys = selection()
        keys.keyDisplayEnabled = true
        keys.keyDisplayMode = .allKeys
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: keys,
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .fullKeysPassword, severity: .advisory)))
    }

    @Test func focusWithoutExitWarnsItStaysOn() {
        var focus = selection()
        focus.focusShortcutName = "Record"
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: focus,
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: nil))
        #expect(warnings.contains(.init(kind: .focusStaysOn, severity: .advisory)))
    }

    @Test func lowStorageWarns() {
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: selection(),
                permissions: granted(),
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(),
                freeBytes: 100 * 1024 * 1024))
        #expect(warnings.contains(.init(kind: .storageLow, severity: .advisory)))
    }

    @Test func modelGatesStartOnBlocking() async {
        let model = await MainActor.run {
            RecordingSetupModel(permissions: granted())
        }
        #expect(await MainActor.run { model.canStart } == true)
        await MainActor.run {
            model.permissions.screen = .denied
        }
        #expect(await MainActor.run { model.canStart } == false)
    }

    @Test func selectionRoundTripsPrefs() {
        var prefs = RecordingPrefs()
        prefs.micEnabled = true
        prefs.micDeviceUID = "mic-1"
        prefs.keyDisplayMode = .allKeys
        let selection = RecordingSetupSelection(prefs: prefs, target: .display(index: 1, name: "Dell"))
        #expect(selection.micEnabled == true)
        #expect(selection.micUID == "mic-1")
        #expect(selection.keyDisplayMode == .allKeys)
        #expect(selection.gifFlavor == false)
        #expect(selection.target == .display(index: 1, name: "Dell"))
        #expect(selection.cameraPosition == .bottomRight)
    }
}

@Suite struct LevelSmootherTests {
    @Test func attackFollowsOnsetsFast() {
        var smoother = LevelSmoother()
        let first = smoother.push(1.0, at: 0)
        #expect(first > 0.5)
    }

    @Test func releaseDecaysSlowly() {
        var smoother = LevelSmoother()
        smoother.push(1.0, at: 0)
        let decayed = smoother.push(0, at: 0.1)
        #expect(decayed > 0.4)
        #expect(decayed < 0.6)
    }

    @Test func clippingLatchesAndClearsAfterQuietStretch() {
        var smoother = LevelSmoother(clipHoldSeconds: 1)
        smoother.push(1.0, at: 0)
        #expect(smoother.isClipping == true)
        smoother.push(0.1, at: 0.5)
        #expect(smoother.isClipping == true)
        smoother.push(0.1, at: 2.0)
        #expect(smoother.isClipping == false)
    }
}

@Suite struct RecordingHUDModelTests {
    @Test @MainActor func phaseDrivesControls() {
        let model = RecordingHUDModel()
        model.setPhase(.recording)
        #expect(model.showsPause == true)
        #expect(model.showsResume == false)
        #expect(model.isBusy == false)
        model.setPhase(.paused)
        #expect(model.showsPause == false)
        #expect(model.showsResume == true)
        model.setPhase(.finalizing)
        #expect(model.isBusy == true)
    }

    @Test @MainActor func muteZeroesTheMeter() {
        let model = RecordingHUDModel()
        model.pushLevels(mic: 0.8, system: 0.4, at: 0)
        #expect(model.micLevel > 0)
        model.setMicMuted(true)
        #expect(model.micLevel == 0)
        #expect(model.isMicClipping == false)
        model.pushLevels(mic: 0.8, system: 0.4, at: 1)
        #expect(model.micLevel == 0)
        #expect(model.systemLevel > 0)
    }

    @Test @MainActor func actionsFireCallbacks() {
        let model = RecordingHUDModel()
        var fired: [String] = []
        model.onPause = { fired.append("pause") }
        model.onStop = { fired.append("stop") }
        model.onToggleMicMute = { fired.append("mute") }
        model.pause()
        model.stop()
        model.toggleMicMute()
        #expect(fired == ["pause", "stop", "mute"])
    }
}

@Suite struct RecordingCountdownModelTests {
    @Test @MainActor func ticksDownThenFinishes() {
        let model = RecordingCountdownModel()
        var ticks: [Int] = []
        model.onTick = { ticks.append($0) }
        model.start(seconds: 2)
        model.tick()
        model.tick()
        #expect(model.isFinished == true)
        #expect(ticks == [1, 0])
        model.tick()
        #expect(ticks == [1, 0])
    }

    @Test @MainActor func cancelStopsTicks() {
        let model = RecordingCountdownModel()
        var cancelled = false
        model.onCancel = { cancelled = true }
        model.start(seconds: 3)
        model.cancel()
        model.tick()
        #expect(model.isFinished == false)
        #expect(model.isCancelled == true)
        #expect(cancelled == true)
    }

    @Test @MainActor func zeroStartsFinished() {
        let model = RecordingCountdownModel()
        model.start(seconds: 0)
        #expect(model.isFinished == true)
        #expect(model.isRunning == false)
    }
}

@Suite struct CameraBubbleLayoutTests {
    @Test func cornerRectPreservesAspect() {
        let rect = CameraBubbleLayout.rect(
            outputWidth: 1920, outputHeight: 1080, cameraAspect: 16 / 9,
            position: .bottomRight)
        #expect(abs(rect.width - 0.22) < 0.001)
        #expect(abs(rect.x - (1 - 0.03 - 0.22)) < 0.001)
        // 16:9 camera in a 16:9 frame: square-ish normalized box.
        #expect(abs(rect.height - 0.22) < 0.01)
        #expect(rect.y + rect.height <= 1.001)
    }

    @Test func topLeftAnchorsAtMargin() {
        let rect = CameraBubbleLayout.rect(
            outputWidth: 1920, outputHeight: 1080, cameraAspect: 4 / 3,
            position: .topLeft)
        #expect(abs(rect.x - 0.03) < 0.001)
        #expect(abs(rect.y - 0.03) < 0.001)
    }

    @Test func fullscreenFitsWithMargin() {
        let rect = CameraBubbleLayout.fullscreenRect(
            outputWidth: 1920, outputHeight: 1080, cameraAspect: 16 / 9)
        #expect(abs(rect.width - 0.96) < 0.01)
        #expect(abs(rect.height - 0.96) < 0.01)
        #expect(abs(rect.x - 0.02) < 0.01)
        #expect(abs(rect.y - 0.02) < 0.01)
    }

    @Test func fullscreenLetterboxesPortraitCamera() {
        let rect = CameraBubbleLayout.fullscreenRect(
            outputWidth: 1920, outputHeight: 1080, cameraAspect: 9 / 16)
        #expect(rect.height <= 0.961)
        #expect(rect.width < rect.height)
        #expect(abs(rect.x + rect.width / 2 - 0.5) < 0.001)
    }

    @Test func pixelsScaleToOutput() {
        let pixels = CameraBubbleLayout.pixels(
            OCRecording.NormalizedRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5),
            outputWidth: 1920,
            outputHeight: 1080)
        #expect(pixels == CGRect(x: 960, y: 270, width: 480, height: 540))
    }
}
