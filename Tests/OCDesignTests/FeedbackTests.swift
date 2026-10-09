import Foundation
import OCCore
import OCDesign
import Testing

@Suite struct ToastTests {
    @Test func itemsCarryIdentityAndStyle() {
        let item = ToastItem(message: "Saved", style: .confirmation)
        #expect(item.message == "Saved")
        #expect(item.style == .confirmation)
        #expect(item == ToastItem(id: item.id, message: "Saved", style: .confirmation))
        #expect(item != ToastItem(message: "Saved", style: .warning))
    }

    @Test @MainActor func centerShowsAndDismisses() {
        let center = ToastCenter()
        #expect(center.current == nil)
        center.show("Copied")
        #expect(center.current?.message == "Copied")
        #expect(center.current?.style == .confirmation)
        center.show("Nope", style: .error)
        #expect(center.current?.style == .error)
        center.dismiss()
        #expect(center.current == nil)
    }
}

@Suite struct ErrorPresentationTests {
    @Test func catalogCoversEveryErrorCode() throws {
        let url = try #require(OCDesignBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let codes: [OCError.Code] = [
            .fileStageFailed, .fileCommitFailed, .fileNotFound, .invalidGeometry,
            .invalidSelection, .displayUnavailable, .internalInvariant, .launchAtLoginFailed,
            .clipboardFailed, .soundFailed, .captureFailed, .capturePermissionDenied,
            .captureTargetGone, .captureCancelled, .encodeFailed, .encoderUnavailable,
            .namingFailed, .outputFailed, .sessionBusy, .noRecentCapture, .noStoredArea, .annotationInvalid,
            .projectCorrupt, .projectUnsupportedVersion, .textRecognitionUnavailable, .textRecognitionFailed,
            .textLanguageUnsupported, .scrollNoOverlap, .scrollBoundsExceeded, .scrollDriverUnavailable,
            .scrollSeamMismatch, .scrollNoProgress, .environmentUnsupported, .environmentRestoreSkipped,
        ]
        for code in codes {
            let keys = ErrorPresentation.catalogKeys(for: code)
            #expect(strings[keys.title] != nil, "missing catalog key \(keys.title)")
            #expect(strings[keys.message] != nil, "missing catalog key \(keys.message)")
        }
        for key in ["common.ok", "common.copyDetails", "error.generic.title", "error.generic.message"] {
            #expect(strings[key] != nil, "missing catalog key \(key)")
        }
    }

    @Test func presentationIsStableAndSafe() {
        let error = OCError(
            code: .launchAtLoginFailed, recovery: .openSettings,
            details: ["underlying": "Error Domain=SMAppService Code=1"])
        let presented = ErrorPresentation.present(error)
        #expect(presented.id == "OC-PLAT-001")
        #expect(presented.recovery == .openSettings)
        #expect(presented.detailsSummary.contains("OC-PLAT-001"))
        #expect(presented.detailsSummary.contains("underlying="))
        // Same code always maps to the same identity and keys.
        let again = ErrorPresentation.present(OCError(code: .launchAtLoginFailed))
        #expect(again.id == presented.id)
        #expect(again.title == presented.title)
    }
}
