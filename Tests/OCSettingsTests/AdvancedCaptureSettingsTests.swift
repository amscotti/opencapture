import CoreGraphics
import Foundation
import OCCore
import OCSettings
import Testing

@Suite struct AdvancedCaptureSettingsTests {
    @Test func defaultsAreConservative() {
        let defaults = OCSettingsSnapshot.defaults
        #expect(defaults.scrollDirection == .vertical)
        #expect(defaults.scrollMode == .manual)
        #expect(defaults.scrollSpeed == 1)
        #expect(defaults.scrollWarningLengthPixels == nil)
        #expect(defaults.aioDefaultMode == .area)
        #expect(defaults.aioRememberSelection == true)
        #expect(defaults.lastCaptureArea == nil)
        #expect(defaults.selfTimerSeconds == 0)
        #expect(defaults.excludeDesktopIcons == false)
        #expect(defaults.capturePresets.isEmpty)
        #expect(defaults.activeCapturePresetName == nil)
        #expect(defaults.ocrKeepLineBreaks == true)
        #expect(defaults.ocrLinkDetection == true)
    }

    @Test func storedAreaValidatesDisplayPresenceAndFrame() {
        let area = StoredArea(
            rectAppKit: CGRect(x: 10, y: 10, width: 100, height: 100),
            displayID: 7, displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let same: [(id: UInt32, frame: CGRect)] = [(id: 7, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))]
        let gone: [(id: UInt32, frame: CGRect)] = [(id: 9, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))]
        let moved: [(id: UInt32, frame: CGRect)] = [(id: 7, frame: CGRect(x: 0, y: 0, width: 1200, height: 800))]
        #expect(area.isValid(now: same))
        // Display gone: invalid, never remapped.
        #expect(!area.isValid(now: gone))
        // Same display, changed frame (hotplug/resolution): invalid.
        #expect(!area.isValid(now: moved))
        #expect(!area.isValid(now: []))
    }

    @Test func presetFormatResolverFallsBackCleanly() {
        #expect(ExportImageFormat(capturePresetFormat: "png") == .png)
        #expect(ExportImageFormat(capturePresetFormat: "jpeg") == .jpeg)
        #expect(ExportImageFormat(capturePresetFormat: "heic") == .heic)
        // Unknown or unencodable values resolve to nil so delivery
        // falls back to the configured format.
        #expect(ExportImageFormat(capturePresetFormat: "webp") == nil)
        #expect(ExportImageFormat(capturePresetFormat: "tiff") == nil)
        #expect(ExportImageFormat(capturePresetFormat: "") == nil)
    }

    @Test func screenshotsResetRestoresAdvancedKeys() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.scrollDirection = .horizontal
        snapshot.scrollMode = .automatic
        snapshot.scrollSpeed = 2
        snapshot.scrollWarningLengthPixels = 12_000
        snapshot.aioDefaultMode = .text
        snapshot.aioRememberSelection = false
        snapshot.selfTimerSeconds = 5
        snapshot.excludeDesktopIcons = true
        snapshot.ocrKeepLineBreaks = false
        snapshot.ocrLinkDetection = false
        snapshot.launchAtLogin = true
        let reset = SettingsPane.screenshots.reset(in: snapshot)
        #expect(reset.scrollDirection == .vertical)
        #expect(reset.scrollMode == .manual)
        #expect(reset.scrollSpeed == 1)
        #expect(reset.scrollWarningLengthPixels == nil)
        #expect(reset.aioDefaultMode == .area)
        #expect(reset.aioRememberSelection == true)
        #expect(reset.selfTimerSeconds == 0)
        #expect(reset.excludeDesktopIcons == false)
        #expect(reset.ocrKeepLineBreaks == true)
        #expect(reset.ocrLinkDetection == true)
        // Other panes are untouched.
        #expect(reset.launchAtLogin == true)
    }

    @Test func schemaV4RoundTripsAdvancedKeys() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.scrollDirection = .horizontal
        snapshot.aioDefaultMode = .scroll
        snapshot.lastCaptureArea = StoredArea(
            rectAppKit: CGRect(x: 1, y: 2, width: 3, height: 4),
            displayID: 2, displayFrame: CGRect(x: 0, y: 0, width: 100, height: 100))
        snapshot.selfTimerSeconds = 10
        snapshot.activeCapturePresetName = "Demo"
        let restored = try SettingsMigration.migrate(try SettingsMigration.encode(snapshot))
        #expect(restored == snapshot)
        #expect(restored.schemaVersion == SettingsSchemaVersion.current)
    }

    @Test func capturePresetEnvelopeRoundTrips() throws {
        let payload = CapturePresetPayload(
            format: "png",
            framing: WindowFramingPrefs(background: .wallpaper, padding: 64))
        let envelope = try CapturePresetPayload.envelope(name: "Docs card", payload: payload)
        #expect(envelope.kind == "capture.v1")
        #expect(CapturePresetPayload.decode(envelope) == payload)
    }

    @Test func capturePresetRejectsUnknownKindAndFormat() throws {
        let good = CapturePresetPayload(format: "png", framing: WindowFramingPrefs())
        let wrongKind = PresetEnvelope(
            kind: "background.v1", name: "x",
            payload: try JSONEncoder().encode(good))
        #expect(CapturePresetPayload.decode(wrongKind) == nil)
        let badFormat = try CapturePresetPayload.envelope(
            name: "x",
            payload: CapturePresetPayload(format: "webp", framing: WindowFramingPrefs()))
        // webp is not an encodable still format: reject rather than
        // silently capture a different format.
        #expect(CapturePresetPayload.decode(badFormat) == nil)
    }

    @Test func oldPayloadsDecodeWithAdvancedDefaults() throws {
        // A v3-era payload without the new keys decodes: missing keys
        // fall back to defaults instead of failing the load.
        let minimal = """
            {"snapshot":{"schemaVersion":3,"launchAtLogin":true}}
            """
        let restored = try SettingsMigration.migrate(Data(minimal.utf8))
        #expect(restored.launchAtLogin == true)
        #expect(restored.scrollDirection == .vertical)
        #expect(restored.aioDefaultMode == .area)
        #expect(restored.selfTimerSeconds == 0)
        #expect(restored.schemaVersion == SettingsSchemaVersion.current)
    }
}
