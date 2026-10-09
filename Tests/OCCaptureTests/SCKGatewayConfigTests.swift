import ScreenCaptureKit
import Testing

@testable import OCCapture

@Suite("SCK stream configuration")
struct SCKGatewayConfigTests {
    @Test("Unregistered displays fall back to point dimensions")
    func unregisteredDisplayFallsBackToPoints() {
        let pixels = LiveSCKGateway.displayPixelDimensions(
            displayID: 0xDEAD_BEEF, pointWidth: 1512, pointHeight: 982)
        #expect(pixels.width == 1512)
        #expect(pixels.height == 982)
    }

    @Test("Display configuration requests exactly the physical pixels")
    func displayConfigurationUsesPixelDimensions() {
        let configuration = LiveSCKGateway.displayConfiguration(pixelWidth: 3024, pixelHeight: 1964)
        #expect(configuration.width == 3024)
        #expect(configuration.height == 1964)
        #expect(configuration.shouldBeOpaque)
        #expect(configuration.showsCursor == false)
    }

    @Test("Window configuration disables SCK shadow framing and letterboxing")
    func windowConfigurationOwnsShadowAndScaling() {
        let configuration = LiveSCKGateway.windowConfiguration(pixelSize: CGSize(width: 1200, height: 800))
        #expect(configuration.width == 1200)
        #expect(configuration.height == 800)
        #expect(configuration.ignoreShadowsSingleWindow)
        #expect(configuration.scalesToFit)
        #expect(configuration.shouldBeOpaque == false)
        #expect(configuration.showsCursor == false)
    }
}
