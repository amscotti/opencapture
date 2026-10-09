import Foundation
import OCCore
import Testing

@Suite struct CoreModelTests {
    @Test func errorDescriptionIsStableCode() {
        let error = OCError(code: .invalidGeometry, recovery: .retry, details: ["width": "-1"])
        #expect(error.description == "OC-GEOM-001")
        #expect(error.code == .invalidGeometry)
        #expect(error.recovery == .retry)
        #expect(error.details == ["width": "-1"])
    }

    @Test func actionIDsAreDistinctAndStable() {
        #expect(ActionID.about.rawValue == "app.about")
        #expect(ActionID.quit.rawValue == "app.quit")
        #expect(ActionID.openSettings.rawValue == "app.openSettings")
        #expect(ActionID.about != ActionID.quit)
        #expect(ActionID("app.about") == ActionID.about)
    }

    @Test func historyPinActionIDsAreStable() {
        #expect(ActionID.showHistory.rawValue == "history.show")
        #expect(ActionID.hideOverlays.rawValue == "overlay.hideAll")
        #expect(ActionID.pinsShowAll.rawValue == "pins.showAll")
        #expect(ActionID.pinsHideAll.rawValue == "pins.hideAll")
        #expect(ActionID.pinsCloseAll.rawValue == "pins.closeAll")
        #expect(ActionID.pinsUnlockAll.rawValue == "pins.unlockAll")
    }

    @Test func commandRequestCarriesSource() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let request = CommandRequest(action: .quit, source: .hotkey, issuedAt: fixed)
        #expect(request.action == .quit)
        #expect(request.source == .hotkey)
        #expect(request.issuedAt == fixed)
    }

    @Test func redactMasksValues() {
        #expect(OCLog.redact("abcdef", keeping: 2) == "ab…")
        #expect(OCLog.redact("abcd", keeping: 4) == "abcd")
        #expect(OCLog.redact("", keeping: 4) == "<empty>")
        #expect(OCLog.redact("abcdef", keeping: 0) == "<redacted>")
        #expect(OCLog.subsystem == "com.opencapture")
    }
}
