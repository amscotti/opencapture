import CoreGraphics
import Foundation
import OCCapture
import OCCore
import TestSupport
import Testing

/// The HDR capture shape: 32-bpc float components. Tone mapping must
/// accept it without trapping — the filter's KVC keys are pinned by
/// `CaptureColorTests`-style execution here, because a wrong key
/// raises an uncatchable NSUnknownKeyException at runtime.
@Suite struct CaptureColorFloatTests {
    @Test func tonemapAcceptsFloatComponentsAndBoundsOutput() throws {
        let width = 16
        let height = 16
        let space = try #require(CGColorSpace(name: CGColorSpace.linearSRGB))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 32,
                bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo)
        else {
            throw OCError(code: .captureFailed, details: ["reason": "float-context-unavailable"])
        }
        // Extended-range fill above SDR white.
        let hdr = try #require(CGColor(colorSpace: space, components: [2.0, 1.5, 1.0, 1.0]))
        context.setFillColor(hdr)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        #expect(image.bitsPerComponent == 32, "fixture must be float-component")

        let output = CaptureColor.tonemapToSDR(image)
        #expect(output.width == width && output.height == height)
        #expect(output.bitsPerComponent <= 16, "output must be SDR 8-bit")
        // Tone mapping is a reduction: values land inside SDR bounds.
        let pixel = try #require(SyntheticCaptureImage.pixel(output, pointX: 8, pointY: 8))
        #expect(pixel.alpha == 255)
        #expect(pixel.red <= 255 && pixel.green <= 255)
    }

    @Test func integerSourcesPassThroughBitIdentical() throws {
        let image = try #require(SyntheticCaptureImage.solid(width: 8, height: 8, red: 0.5, green: 0.2, blue: 0.9))
        let output = CaptureColor.tonemapToSDR(image)
        #expect(output === image, "8-bit sources must not be re-rendered")
    }

    @Test func tonemapPreservesDisplayP3Gamut() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
        guard
            let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 32,
                bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo)
        else {
            throw OCError(code: .captureFailed, details: ["reason": "float-p3-unavailable"])
        }
        let displayP3 = try #require(CGColor(colorSpace: space, components: [1.5, 0.2, 0.2, 1.0]))
        context.setFillColor(displayP3)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try #require(context.makeImage())
        let output = CaptureColor.tonemapToSDR(image)
        #expect(OCColorPolicy.classify(output.colorSpace) == .displayP3)
    }
}
