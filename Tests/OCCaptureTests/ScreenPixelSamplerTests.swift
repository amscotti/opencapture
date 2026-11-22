import CoreGraphics
import Foundation
import OCCapture
import OCCore
import TestSupport
import Testing

private actor RecordingSamplerGateway: SCKGateway {
    let displays: [ShareableDisplay]
    let image: CGImage
    private(set) var lastRequestedDisplay: ShareableDisplay?

    init(displays: [ShareableDisplay], image: CGImage) {
        self.displays = displays
        self.image = image
    }

    func shareableContent() async throws -> ShareableContentSnapshot {
        ShareableContentSnapshot(displays: displays, windows: [])
    }

    func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage {
        lastRequestedDisplay = display
        return image
    }

    func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage {
        image
    }
}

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

    @Test func readTonemapsFloatHDRImage() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.linearSRGB))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
        let context = try #require(
            CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 32,
                bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo))
        let hdr = try #require(CGColor(colorSpace: space, components: [2.0, 0.0, 0.0, 1.0]))
        context.setFillColor(hdr)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = try #require(context.makeImage())
        let sampled = try #require(
            SampledColor.read(
                from: image, at: CGPoint(x: 4, y: 4),
                displayFramePoints: CGRect(x: 0, y: 0, width: 8, height: 8), scale: 1))
        #expect(sampled.red > 0.8 && sampled.green < 0.1 && sampled.blue < 0.1)
    }

    @Test func sampleMatchesAppKitSecondaryDisplayAboveMain() async throws {
        // Main display: (0, 0, 1440, 900) in AppKit.
        // Secondary display: stacked above and left at (-1920, 900, 1920, 1200) in AppKit.
        // Quartz frame for secondary: y = 900 - 2100 = -1200.
        let mainAppKit = OCDisplayFrame(
            displayID: 1, framePoints: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: .one)
        let secondaryAppKit = OCDisplayFrame(
            displayID: 2, framePoints: CGRect(x: -1920, y: 900, width: 1920, height: 1200), scale: .one)
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 1920, height: 1200))
        let gateway = RecordingSamplerGateway(
            displays: [
                ShareableDisplay(
                    displayID: 1, frameQuartzPoints: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    pixelWidth: 1440, pixelHeight: 900),
                ShareableDisplay(
                    displayID: 2, frameQuartzPoints: CGRect(x: -1920, y: -1200, width: 1920, height: 1200),
                    pixelWidth: 1920, pixelHeight: 1200),
            ],
            image: card)
        let sampler = ScreenPixelSampler(capture: CaptureService(gateway: gateway))
        // Top-left quadrant in AppKit on secondary display: x = -1800, y = 2000 (near top).
        let sampled = try await sampler.sample(
            at: CGPoint(x: -1800, y: 2000),
            displays: [mainAppKit, secondaryAppKit],
            mainHeightPoints: 900)
        #expect(sampled.red > 0.9 && sampled.green < 0.1 && sampled.blue < 0.1)
        let requested = try #require(await gateway.lastRequestedDisplay)
        #expect(requested.displayID == 2)
    }
}
