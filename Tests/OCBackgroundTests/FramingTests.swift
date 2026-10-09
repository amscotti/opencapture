import CoreGraphics
import Foundation
import OCBackground
import TestSupport
import Testing

@Suite struct FramingRendererTests {
    @Test func canvasExpandsByPadding() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 40, height: 30))
        let composed = try #require(FramingRenderer.compose(base: base, style: FramingStyle(padding: 10)))
        #expect(composed.width == 60)
        #expect(composed.height == 50)
    }

    @Test func colorBackgroundFillsCanvas() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        let style = FramingStyle(padding: 8, background: .color(red: 0, green: 1, blue: 0, alpha: 1))
        let composed = try #require(FramingRenderer.compose(base: base, style: style))
        let corner = try #require(SyntheticCaptureImage.pixel(composed, pointX: 1, pointY: 1))
        #expect(corner.green == 255)
        let center = try #require(SyntheticCaptureImage.pixel(composed, pointX: 16, pointY: 16))
        #expect(center.blue > 100)
    }

    @Test func transparentBackgroundKeepsAlphaOutsideContent() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        let composed = try #require(FramingRenderer.compose(base: base, style: FramingStyle(padding: 8)))
        let corner = try #require(SyntheticCaptureImage.pixel(composed, pointX: 1, pointY: 1))
        #expect(corner.alpha == 0)
    }

    @Test func shadowStyleReportsCanvasSize() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 100, height: 80))
        let size = FramingStyle.transparentShadowed.canvasSize(for: base)
        #expect(size == CGSize(width: 196, height: 176))
    }

    @Test func windowFramingWithoutShadowDropsShadow() {
        let plain = WindowFraming(includeShadow: false).effectiveStyle
        #expect(plain.shadowRadius == 0)
        #expect(plain.shadowOpacity == 0)
        #expect(WindowFraming(includeShadow: true).effectiveStyle.shadowRadius > 0)
    }
}
