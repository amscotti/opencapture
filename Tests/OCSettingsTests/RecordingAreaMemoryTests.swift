import Foundation
import OCSettings
import Testing

@Suite struct RecordingAreaMemoryTests {
    private let frame = CGRect(x: -1200, y: 300, width: 1200, height: 800)
    private let region = CGRect(x: -1100, y: 400, width: 640, height: 360)

    @Test func remembersOnlyAValidRecordingRegionAndHonorsTheToggle() throws {
        var prefs = RecordingPrefs()
        prefs.lastRecordingArea = StoredArea(rectAppKit: region, displayID: 42, displayFrame: frame)
        #expect(prefs.rememberedArea(displays: [(42, frame)]) == region)
        #expect(prefs.rememberedArea(displays: [(43, frame)]) == nil)
        #expect(prefs.rememberedArea(displays: [(42, frame.offsetBy(dx: 1, dy: 0))]) == nil)
        prefs.rememberLastArea = false
        #expect(prefs.rememberedArea(displays: [(42, frame)]) == nil)
        let roundTrip = try JSONDecoder().decode(RecordingPrefs.self, from: JSONEncoder().encode(prefs))
        #expect(roundTrip == prefs)
    }

    @Test func oldPreferencesKeepThePreviouslyStoredToggle() throws {
        let legacy = try JSONDecoder().decode(RecordingPrefs.self, from: Data(#"{"rememberLastArea":false}"#.utf8))
        #expect(!legacy.rememberLastArea)
        #expect(legacy.lastRecordingArea == nil)
    }
}
