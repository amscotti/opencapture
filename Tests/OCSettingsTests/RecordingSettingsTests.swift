import Foundation
import Testing

@testable import OCCore
@testable import OCSettings

@Suite struct RecordingSettingsTests {
    @Test func defaultsAreConservative() {
        let recording = OCSettingsSnapshot.defaults.recording
        #expect(recording.qualityPreset == .balanced1080p30)
        #expect(recording.codec == .h264)
        #expect(recording.micEnabled == false)
        #expect(recording.systemAudioEnabled == true)
        #expect(recording.cameraEnabled == false)
        #expect(recording.keyDisplayMode == .modifiersOnly)
        #expect(recording.keyDisplayEnabled == false)
        #expect(recording.retainEditableSources == true)
        #expect(recording.preventDisplaySleep == true)
        #expect(recording.focusShortcutName == nil)
        #expect(recording.clampedCountdown == 3)
    }

    @Test func countdownClampsToZeroThroughTen() {
        var prefs = RecordingPrefs()
        prefs.countdownSeconds = 99
        #expect(prefs.clampedCountdown == 10)
        prefs.countdownSeconds = -4
        #expect(prefs.clampedCountdown == 0)
    }

    @Test func snapshotRoundTripsRecordingPrefs() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.recording.micEnabled = true
        snapshot.recording.micDeviceUID = "uid-1"
        snapshot.recording.cameraShape = .rectangle
        snapshot.recording.keyDisplayMode = .allKeys
        let data = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(OCSettingsSnapshot.self, from: data)
        #expect(restored.recording == snapshot.recording)
        #expect(restored.schemaVersion == SettingsSchemaVersion.current)
    }

    @Test func legacyPayloadsGainRecordingDefaults() throws {
        let minimal = """
            {"snapshot":{"schemaVersion":5,"launchAtLogin":true}}
            """
        let restored = try SettingsMigration.migrate(Data(minimal.utf8))
        #expect(restored.launchAtLogin == true)
        #expect(restored.recording == RecordingPrefs())
        #expect(restored.schemaVersion == SettingsSchemaVersion.current)
    }

    @Test func recordingPaneResetRestoresPrefsAndRules() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.recording.micEnabled = true
        snapshot.recording.gifQuality = 0.1
        snapshot.afterCapture.recording.autoSave = true
        snapshot.afterCapture.autoSave = false
        let reset = SettingsPane.recording.reset(in: snapshot)
        #expect(reset.recording == RecordingPrefs())
        #expect(reset.afterCapture.recording == ReservedRecordingRules())
        // Image rules belong to the Screenshots pane, not Recording.
        #expect(reset.afterCapture.autoSave == false)
    }

    @Test func aioRecordModeRoundTrips() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.aioDefaultMode = .record
        let data = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(OCSettingsSnapshot.self, from: data)
        #expect(restored.aioDefaultMode == .record)
    }
}
