import Foundation
import OCDesign
import Testing

@Suite struct DesignTests {
    @Test func hexParsesSixDigitColors() {
        let rgba = OCHexColor.parse("#2E6BFF")
        #expect(rgba?.red == 46.0 / 255.0)
        #expect(rgba?.green == 107.0 / 255.0)
        #expect(rgba?.blue == 1)
        #expect(rgba?.alpha == 1)
        #expect(OCHexColor.parse("2E6BFF") == rgba)
    }

    @Test func hexParsesShortAndAlphaForms() {
        #expect(OCHexColor.parse("#FFF") == OCHexColor.RGBA(red: 1, green: 1, blue: 1))
        #expect(OCHexColor.parse("#0000") == OCHexColor.RGBA(red: 0, green: 0, blue: 0, alpha: 0))
        let half = OCHexColor.parse("#FF000080")
        #expect(half?.red == 1)
        #expect(half?.green == 0)
        #expect(half?.blue == 0)
        #expect(half?.alpha == 128.0 / 255.0)
    }

    @Test func hexRejectsInvalidInput() {
        #expect(OCHexColor.parse("") == nil)
        #expect(OCHexColor.parse("blue") == nil)
        #expect(OCHexColor.parse("#12") == nil)
        #expect(OCHexColor.parse("#GGGGGG") == nil)
        #expect(OCHexColor.parse("rgb(0,0,0)") == nil)
        #expect(OCHexColor.parse("#123456789") == nil)
    }

    @Test func tokenHexValuesParse() {
        #expect(OCHexColor.parse(OCDesignTokens.Color.accentPrimaryHex) != nil)
        #expect(OCHexColor.parse(OCDesignTokens.Color.canvasDarkHex) != nil)
        #expect(OCHexColor.parse(OCDesignTokens.Color.canvasLightHex) != nil)
    }

    @Test func tokenGeometryIsOnGrid() {
        #expect(OCDesignTokens.Geometry.paddingXS == OCDesignTokens.Geometry.grid)
        #expect(OCDesignTokens.Geometry.paddingS == 2 * OCDesignTokens.Geometry.grid)
        #expect(OCDesignTokens.Geometry.paddingM == 3 * OCDesignTokens.Geometry.grid)
        #expect(OCDesignTokens.Geometry.paddingL == 4 * OCDesignTokens.Geometry.grid)
        #expect(OCDesignTokens.Geometry.hitTarget >= OCDesignTokens.Geometry.hitTargetMinimum)
    }

    @Test func shadowTokensMatchSpec() {
        let direct = OCDesignTokens.Shadow.qaCardDirect
        #expect(direct == OCDesignTokens.ShadowSpec(radius: 20, offsetX: 0, offsetY: 2, opacity: 0.12))
        let ambient = OCDesignTokens.Shadow.qaCardAmbient
        #expect(ambient == OCDesignTokens.ShadowSpec(radius: 30, offsetX: 0, offsetY: 10, opacity: 0.08))
        #expect(
            OCDesignTokens.Shadow.soft
                == OCDesignTokens.ShadowSpec(radius: 4, offsetX: 0, offsetY: 1, opacity: 0.16))
        #expect(
            OCDesignTokens.Shadow.toolbar
                == OCDesignTokens.ShadowSpec(radius: 14, offsetX: 0, offsetY: 2, opacity: 0.15))
    }

    @Test func selectionBorderConvertsPhysicalPixelsByScale() {
        let border = OCDesignTokens.SelectionBorder.self
        #expect(border.outerPhysicalPixels == 2)
        #expect(border.innerPhysicalPixels == 1)
        #expect(border.points(physicalPixels: 2, scale: 1) == 2)
        #expect(border.points(physicalPixels: 2, scale: 2) == 1)
        #expect(border.points(physicalPixels: 1, scale: 2) == 0.5)
        #expect(border.points(physicalPixels: 2, scale: 0) == 2)
    }

    @Test func overlayDimRangeContainsDefault() {
        #expect(OCDesignTokens.Color.overlayDimOpacityMin == 0.30)
        #expect(OCDesignTokens.Color.overlayDimOpacityMax == 0.60)
        #expect(OCDesignTokens.Color.overlayDimOpacity == 0.45)
    }

    @Test func seedCatalogShipsInPackageBundle() throws {
        // `swift build` copies the catalog uncompiled, so this test verifies
        // the catalog ships in the module bundle and is well-formed with the
        // expected key. Xcode's compile-and-resolve path is verified against
        // the built app bundle during gate review.
        let url = try #require(OCDesignBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let entry = try #require(strings["common.ok"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])
        let english = try #require(localizations["en"] as? [String: Any])
        let unit = try #require(english["stringUnit"] as? [String: Any])
        #expect(unit["value"] as? String == "OK")
        #expect(catalog["sourceLanguage"] as? String == "en")
    }

    @Test func toastAnnouncementKeysExist() throws {
        let url = try #require(OCDesignBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in ["toast.confirmed", "toast.warning", "toast.error"] {
            #expect(strings[key] != nil, "missing catalog key \(key)")
        }
    }
}
