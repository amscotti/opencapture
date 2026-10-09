import CoreGraphics
import Foundation
import OCCapture
import TestSupport
import Testing

@Suite struct ScreenPixelSamplerTests {
    @Test func readFindsQuadrantColors() throws {
        // Quadrant card: top-left red, top-right green, bottom-left
        // blue, bottom-right white (Quartz point space).
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        let topLeft = try #require(
            SampledColor.read(from: card, at: CGPoint(x: 16, y: 48), displayFramePoints: frame, scale: 1))
        #expect(topLeft.red > 0.9 && topLeft.green < 0.1)
        let topRight = try #require(
            SampledColor.read(from: card, at: CGPoint(x: 48, y: 48), displayFramePoints: frame, scale: 1))
        #expect(topRight.green > 0.9 && topRight.red < 0.1)
        let bottomLeft = try #require(
            SampledColor.read(from: card, at: CGPoint(x: 16, y: 16), displayFramePoints: frame, scale: 1))
        #expect(bottomLeft.blue > 0.9 && bottomLeft.red < 0.1)
        let bottomRight = try #require(
            SampledColor.read(from: card, at: CGPoint(x: 48, y: 16), displayFramePoints: frame, scale: 1))
        #expect(bottomRight.red > 0.9 && bottomRight.green > 0.9 && bottomRight.blue > 0.9)
    }

    @Test func readHonorsDisplayOffsetAndScale() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        // Retina display offset in desktop space: point (1064, 32) maps
        // to pixel (128-?, ...) — inside the 64px image at 2x.
        let frame = CGRect(x: 1000, y: 0, width: 32, height: 32)
        let color = try #require(
            SampledColor.read(
                from: card, at: CGPoint(x: 1008, y: 24), displayFramePoints: frame, scale: 2))
        // Pixel (16, 16-from-top): top-left quadrant → red.
        #expect(color.red > 0.9 && color.blue < 0.1)
    }

    @Test func readRejectsOutOfBounds() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        #expect(SampledColor.read(from: card, at: CGPoint(x: 200, y: 200), displayFramePoints: frame, scale: 1) == nil)
        #expect(SampledColor.read(from: card, at: CGPoint(x: -1, y: 10), displayFramePoints: frame, scale: 1) == nil)
    }

    private func solidColorImage(
        red: UInt8, green: UInt8, blue: UInt8, bitmapInfo: UInt32
    ) throws -> CGImage {
        let width = 4
        let height = 4
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: bitmapInfo))
        context.setFillColor(
            CGColor(
                srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255,
                blue: CGFloat(blue) / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    @Test func readHonorsLittleEndianBGRAFromLiveCaptureLayouts() throws {
        // BGRA: premultipliedFirst + byteOrder32Little — the layout live
        // ScreenCaptureKit delivers. Historically read as ARGB, swapping
        // red/green and reporting blue as alpha.
        let bgraInfo =
            CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let bgra = try solidColorImage(red: 255, green: 0, blue: 0, bitmapInfo: bgraInfo)
        let frame = CGRect(x: 0, y: 0, width: 4, height: 4)
        let color = try #require(
            SampledColor.read(from: bgra, at: CGPoint(x: 2, y: 2), displayFramePoints: frame, scale: 1))
        #expect(color.red > 0.9)
        #expect(color.green < 0.1)
        #expect(color.blue < 0.1)
    }

    @Test func readHonorsLittleEndianABGR() throws {
        // ABGR: premultipliedLast + byteOrder32Little.
        let abgrInfo =
            CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let abgr = try solidColorImage(red: 0, green: 255, blue: 0, bitmapInfo: abgrInfo)
        let frame = CGRect(x: 0, y: 0, width: 4, height: 4)
        let color = try #require(
            SampledColor.read(from: abgr, at: CGPoint(x: 2, y: 2), displayFramePoints: frame, scale: 1))
        #expect(color.green > 0.9)
        #expect(color.red < 0.1)
        #expect(color.blue < 0.1)
    }
}
