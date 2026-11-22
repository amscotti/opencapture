import CoreGraphics
import Foundation
import OCCore
import TestSupport
import Testing

@testable import OCCapture

@Suite struct ImageCropTests {
    @Test func cropSelectsTopLeftQuadrant() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let cropped = try #require(ImageCrop.crop(card, toQuartzPixels: CGRect(x: 0, y: 0, width: 32, height: 32)))
        #expect(cropped.width == 32)
        #expect(cropped.height == 32)
        let pixel = try #require(SyntheticCaptureImage.pixel(cropped, pointX: 4, pointY: 4))
        #expect(pixel.red == 255)
        #expect(pixel.green == 0)
        #expect(pixel.blue == 0)
    }

    @Test func cropSelectsBottomRightQuadrant() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let cropped = try #require(ImageCrop.crop(card, toQuartzPixels: CGRect(x: 32, y: 32, width: 32, height: 32)))
        let pixel = try #require(SyntheticCaptureImage.pixel(cropped, pointX: 4, pointY: 4))
        #expect(pixel.red == 255)
        #expect(pixel.green == 255)
        #expect(pixel.blue == 255)
    }

    @Test func cropClipsToImageBounds() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let cropped = try #require(ImageCrop.crop(card, toQuartzPixels: CGRect(x: 48, y: 48, width: 64, height: 64)))
        #expect(cropped.width == 16)
        #expect(cropped.height == 16)
    }

    @Test func cropOutsideImageReturnsNil() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        #expect(ImageCrop.crop(card, toQuartzPixels: CGRect(x: 100, y: 100, width: 8, height: 8)) == nil)
    }
}

@Suite struct NotchPolicyTests {
    @Test func zeroStripPassesImageThrough() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let result = NotchPolicy.cropTopStrip(card, stripPoints: 0, scale: 2)
        #expect(result.width == card.width)
        #expect(result.height == card.height)
    }

    @Test func stripCropsTopRows() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        // 16 points at 2x removes the top 32 pixel rows (red/green band).
        let result = NotchPolicy.cropTopStrip(card, stripPoints: 16, scale: 2)
        #expect(result.height == 32)
        let pixel = try #require(SyntheticCaptureImage.pixel(result, pointX: 4, pointY: 4))
        #expect(pixel.blue == 255)
    }

    @Test func oversizedStripKeepsImage() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let result = NotchPolicy.cropTopStrip(card, stripPoints: 100, scale: 2)
        #expect(result.height == card.height)
    }
}

@Suite struct CaptureColorTests {
    @Test func preservePolicyIsIdentity() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let result = CaptureColor.applyPolicy(card, policy: .preserve)
        #expect(result.width == card.width)
        #expect(result.height == card.height)
    }

    @Test func srgbConversionProducesSRGBImage() throws {
        guard let p3Space = CGColorSpace(name: CGColorSpace.displayP3) else {
            Issue.record("Display-P3 color space unavailable")
            return
        }
        let card = try #require(SyntheticCaptureImage.quadrantCard(space: p3Space))
        let result = CaptureColor.applyPolicy(card, policy: .convertToSRGB)
        #expect(OCColorPolicy.classify(result.colorSpace) == .sRGB)
        #expect(result.width == card.width)
    }

    @Test func downscaleHalvesRetinaDimensions() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let result = CaptureColor.downscaleTo1x(card, sourceScale: .retina)
        #expect(result.width == 32)
        #expect(result.height == 32)
        let kept = CaptureColor.downscaleTo1x(card, sourceScale: .one)
        #expect(kept.width == 64)
    }

    @Test func downscaleOddPixelsFillsIntegerBoundsWithoutTransparentBorder() throws {
        let odd = try #require(
            SyntheticCaptureImage.solid(width: 65, height: 65, red: 0.2, green: 0.6, blue: 0.8, alpha: 1))
        let result = CaptureColor.downscaleTo1x(odd, sourceScale: .retina)
        #expect(result.width == 33)
        #expect(result.height == 33)
        let edgePixel = try #require(SyntheticCaptureImage.pixel(result, pointX: 32, pointY: 32))
        #expect(edgePixel.alpha == 255)
    }

    @Test func tonemapLeavesSDRUntouched() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let result = CaptureColor.tonemapToSDR(card)
        let before = try #require(SyntheticCaptureImage.pixel(card, pointX: 4, pointY: 4))
        let after = try #require(SyntheticCaptureImage.pixel(result, pointX: 4, pointY: 4))
        #expect(before == after)
    }

    @Test func cursorCompositesAtHotspot() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 0))
        let stampImage = try #require(SyntheticCaptureImage.solid(width: 8, height: 8, red: 1, green: 1, blue: 1))
        let stamp = CursorStamp(
            image: stampImage, hotspot: CGPoint(x: 0, y: 0),
            positionQuartzPoints: CGPoint(x: 10, y: 10), scale: .one)
        let result = CaptureColor.compositeCursor(
            base: base, stamp: stamp, outputScale: .one, outputOriginQuartzPoints: .zero)
        #expect(result.applied)
        let pixel = try #require(SyntheticCaptureImage.pixel(result.image, pointX: 12, pointY: 12))
        #expect(pixel.red == 255)
        let clear = try #require(SyntheticCaptureImage.pixel(result.image, pointX: 40, pointY: 40))
        #expect(clear.red == 0)
    }

    @Test func outsideCursorLeavesBaseUntouched() throws {
        let base = try #require(SyntheticCaptureImage.solid())
        let stampImage = try #require(SyntheticCaptureImage.solid(width: 8, height: 8))
        let stamp = CursorStamp(
            image: stampImage, hotspot: CGPoint(x: 0, y: 0),
            positionQuartzPoints: CGPoint(x: 500, y: 500), scale: .one)
        let result = CaptureColor.compositeCursor(
            base: base, stamp: stamp, outputScale: .one, outputOriginQuartzPoints: .zero)
        #expect(!result.applied)
    }
}

@Suite struct AreaStitchTests {
    @Test func singleSourceStitchCropsSelection() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let source = StitchSource(
            image: card,
            frameQuartzPoints: CGRect(x: 0, y: 0, width: 64, height: 64),
            scale: .one)
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 0, y: 0, width: 32, height: 32),
            displayIDs: [1], outputScale: .one)
        let stitched = try #require(AreaStitch.stitch(sources: [source], selection: selection))
        #expect(stitched.width == 32)
        #expect(stitched.height == 32)
        let pixel = try #require(SyntheticCaptureImage.pixel(stitched, pointX: 4, pointY: 4))
        #expect(pixel.red == 255)
        #expect(pixel.green == 0)
    }

    @Test func spanningStitchJoinsTilesWithoutSeamShift() throws {
        let left = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 1, green: 0, blue: 0))
        let right = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 1))
        let sources = [
            StitchSource(image: left, frameQuartzPoints: CGRect(x: 0, y: 0, width: 64, height: 64), scale: .one),
            StitchSource(image: right, frameQuartzPoints: CGRect(x: 64, y: 0, width: 64, height: 64), scale: .one),
        ]
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 32, y: 0, width: 64, height: 64),
            displayIDs: [1, 2], outputScale: .one)
        let stitched = try #require(AreaStitch.stitch(sources: sources, selection: selection))
        #expect(stitched.width == 64)
        let leftPixel = try #require(SyntheticCaptureImage.pixel(stitched, pointX: 4, pointY: 4))
        #expect(leftPixel.red == 255)
        let rightPixel = try #require(SyntheticCaptureImage.pixel(stitched, pointX: 60, pointY: 4))
        #expect(rightPixel.blue == 255)
    }
}

@Suite struct WindowDiscoveryTests {
    @Test func hitTestPicksFrontmostContainingWindow() {
        // Front-to-back input order: the first containing window wins.
        let windows = [
            ShareableWindow(
                windowID: 11, title: "front", appBundleID: nil, appName: nil,
                frameQuartzPoints: CGRect(x: 50, y: 50, width: 100, height: 100), isOnScreen: true, layer: 0),
            ShareableWindow(
                windowID: 10, title: "back", appBundleID: nil, appName: nil,
                frameQuartzPoints: CGRect(x: 0, y: 0, width: 200, height: 200), isOnScreen: true, layer: 0),
        ]
        #expect(WindowDiscovery.window(at: CGPoint(x: 60, y: 60), in: windows)?.windowID == 11)
        #expect(WindowDiscovery.window(at: CGPoint(x: 10, y: 10), in: windows)?.windowID == 10)
        #expect(WindowDiscovery.window(at: CGPoint(x: 500, y: 500), in: windows) == nil)
    }

    @Test func hitTestSkipsOffscreenWindows() {
        let windows = [
            ShareableWindow(
                windowID: 12, title: nil, appBundleID: nil, appName: nil,
                frameQuartzPoints: CGRect(x: 0, y: 0, width: 200, height: 200), isOnScreen: false, layer: 0)
        ]
        #expect(WindowDiscovery.window(at: CGPoint(x: 10, y: 10), in: windows) == nil)
    }
}

@Suite struct FrozenFrameStoreTests {
    @Test func storesAndClearsFrames() async throws {
        let store = FrozenFrameStore()
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let frame = FrozenFrame(
            key: .display(displayID: 1), image: card, capturedAt: 1,
            coveragePoints: CGRect(x: 0, y: 0, width: 64, height: 64), scale: .one)
        await store.store(frame)
        #expect(await store.count == 1)
        #expect(await store.frame(for: .display(displayID: 1)) == frame)
        await store.remove(for: .display(displayID: 1))
        #expect(await store.frame(for: .display(displayID: 1)) == nil)
    }

    @Test func frozenCropExtractsSelection() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let frame = FrozenFrame(
            key: .display(displayID: 1), image: card, capturedAt: 1,
            coveragePoints: CGRect(x: 0, y: 0, width: 64, height: 64), scale: .one)
        let cropped = try #require(
            FrozenCrop.cropArea(frame, selectionQuartzPoints: CGRect(x: 32, y: 0, width: 32, height: 32)))
        let pixel = try #require(SyntheticCaptureImage.pixel(cropped, pointX: 4, pointY: 4))
        #expect(pixel.green == 255)
    }
}

@Suite struct SCKErrorMapperTests {
    @Test func mapsPermissionSignature() {
        let mapped = SCKErrorMapper.map(NSError(domain: "com.apple.ScreenCaptureKit", code: -3801))
        #expect(mapped.code == .capturePermissionDenied)
        #expect(mapped.recovery == .openSettings)
    }

    @Test func mapsGenericFailure() {
        let mapped = SCKErrorMapper.map(NSError(domain: "com.apple.ScreenCaptureKit", code: -1))
        #expect(mapped.code == .captureFailed)
    }

    @Test func keepsCancellationDistinct() {
        #expect(SCKErrorMapper.map(CancellationError()).code == .captureCancelled)
    }
}
