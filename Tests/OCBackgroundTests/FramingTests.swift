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
        #expect(plain.padding == 0)
        #expect(WindowFraming(includeShadow: true).effectiveStyle.shadowRadius > 0)
        let withColor = WindowFraming(
            includeShadow: false,
            style: FramingStyle(padding: 24, background: .color(red: 1, green: 0, blue: 0, alpha: 1))
        ).effectiveStyle
        #expect(withColor.padding == 24)
    }

    @Test func roundedCornerDropShadowRendersOutsideContent() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 60, height: 60, red: 1, green: 1, blue: 1))
        let style = FramingStyle(
            padding: 32, background: .none, contentCornerRadius: 14, shadowRadius: 16, shadowOpacity: 0.7,
            shadowOffsetY: 8)
        let framed = try #require(FramingRenderer.compose(base: base, style: style))
        let bgStyle = BackgroundStyle(
            fill: .none, padding: 32, contentCornerRadius: 14,
            shadowRadius: 16, shadowOpacity: 0.7, shadowOffsetY: 8)
        let layered = try #require(BackgroundRenderer.compose(content: base, style: bgStyle))
        for output in [framed, layered] {
            // Directly below content (x=62, y=95: inside drop shadow, outside content rect [32..<92]).
            let below = try #require(SyntheticCaptureImage.pixel(output, pointX: 62, pointY: 95))
            #expect(below.alpha > 10)
            // Corner arc cutout just inside bounding box top-left (33, 33): clipped away from white content.
            let cornerCut = try #require(SyntheticCaptureImage.pixel(output, pointX: 33, pointY: 33))
            #expect(cornerCut.red < 200)
        }
    }

    @Test func grayscaleBaseWithColorAndAspectFillCustomImage() throws {
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard
            let grayContext = CGContext(
                data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let grayBase = grayContext.makeImage()
        else {
            Issue.record("expected grayscale CGImage")
            return
        }
        let colored = try #require(
            FramingRenderer.compose(
                base: grayBase,
                style: FramingStyle(padding: 8, background: .color(red: 0, green: 0.8, blue: 0.2, alpha: 1))))
        let greenCorner = try #require(SyntheticCaptureImage.pixel(colored, pointX: 1, pointY: 1))
        #expect(greenCorner.green > 180 && greenCorner.red < 20)

        // Wide 40x10 red+blue custom wallpaper placed into square canvas must aspect-fill cleanly.
        let wideWallpaper = try #require(SyntheticCaptureImage.quadrantCard(width: 40, height: 10))
        let bgLayer = try #require(
            BackgroundRenderer.renderBackgroundLayer(
                canvasSize: CGSize(width: 40, height: 40),
                style: BackgroundStyle(fill: .customImage(assetName: "assets/wp.png"), padding: 0),
                colorSpace: nil, bitsPerComponent: 8,
                assets: { $0 == "assets/wp.png" ? wideWallpaper : nil }))
        let edgePixel = try #require(SyntheticCaptureImage.pixel(bgLayer, pointX: 20, pointY: 2))
        #expect(edgePixel.alpha == 255)
    }
}
