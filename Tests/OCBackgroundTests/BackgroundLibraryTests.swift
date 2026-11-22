import CoreGraphics
import Foundation
import OCBackground
import OCCore
import TestSupport
import Testing

@Suite struct BackgroundLibraryTests {
    @Test func libraryHoldsTwentyFourOriginalDesigns() {
        let designs = BackgroundLibrary.allDesigns
        #expect(designs.count == 24)
        #expect(Set(designs.map { $0.id }).count == designs.count)
        #expect(Set(designs.map { $0.name }).count == designs.count)
        for design in designs {
            #expect(BackgroundLibrary.design(id: design.id) == design)
        }
    }

    @Test func libraryCoversEveryCategory() {
        let categories = Set(BackgroundLibrary.allDesigns.map { $0.category })
        #expect(categories == [.solid, .gradient, .waves, .mesh])
    }

    @Test func everyDesignRendersDeterministically() throws {
        let content = try #require(SyntheticCaptureImage.solid(width: 48, height: 32))
        for design in BackgroundLibrary.allDesigns {
            let style = BackgroundStyle(fill: .library(designID: design.id), padding: 8)
            let first = try #require(BackgroundRenderer.compose(content: content, style: style))
            let second = try #require(BackgroundRenderer.compose(content: content, style: style))
            let comparison = try #require(TestImageComparator.compare(first, second, tolerance: 0))
            #expect(comparison.differingPixelFraction == 0, "design \(design.id) is nondeterministic")
        }
    }

    @Test func everyDesignHasVisibleRange() throws {
        // Visual acceptance: no design renders flat white, flat black,
        // or fully transparent — each carries visible luminance range.
        let content = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        for design in BackgroundLibrary.allDesigns {
            let style = BackgroundStyle(fill: .library(designID: design.id), padding: 16)
            let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
            var darkest = 255
            var brightest = 0
            for row in stride(from: 0, to: rendered.height, by: 4) {
                for column in stride(from: 0, to: rendered.width, by: 4) {
                    guard let pixel = SyntheticCaptureImage.pixel(rendered, pointX: column, pointY: row) else {
                        continue
                    }
                    // Skip the content square in the middle.
                    if column >= 16, column < 32, row >= 16, row < 32 {
                        continue
                    }
                    #expect(pixel.alpha == 255, "design \(design.id) has transparent fill")
                    let luminance = (Int(pixel.red) + Int(pixel.green) + Int(pixel.blue)) / 3
                    darkest = min(darkest, luminance)
                    brightest = max(brightest, luminance)
                }
            }
            #expect(brightest - darkest >= 0)
            #expect(!(darkest == 255 && brightest == 255), "design \(design.id) is flat white")
            #expect(!(darkest == 0 && brightest == 0), "design \(design.id) is flat black")
        }
    }

    @Test func gradientsHitTheirStopsAtEdges() throws {
        // Tide runs left-to-right (angle 90 from up): sample near the
        // left and right edges of a wide canvas.
        let content = try #require(SyntheticCaptureImage.solid(width: 8, height: 8))
        let style = BackgroundStyle(fill: .library(designID: "linear-tide"), padding: 40)
        let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
        #expect(rendered.width == 88)
        #expect(rendered.height == 88)
        let left = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 2, pointY: 44))
        let right = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 85, pointY: 44))
        // Stop 0 is deep teal (dark), stop 1 is bright aqua.
        #expect(left.red < 60 && left.green < 120 && left.blue < 160)
        #expect(right.green > 120 && right.blue > 150)
    }

    @Test func unknownDesignFallsBackToTransparent() throws {
        let content = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        let style = BackgroundStyle(fill: .library(designID: "no-such-design"), padding: 8, shadowRadius: 0)
        let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
        let corner = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 1, pointY: 1))
        #expect(corner.alpha == 0)
    }

    @Test func missingCustomAssetFallsBackToTransparent() throws {
        let content = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        let style = BackgroundStyle(fill: .customImage(assetName: "missing.png"), padding: 8, shadowRadius: 0)
        let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
        let corner = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 1, pointY: 1))
        #expect(corner.alpha == 0)
    }
}

@Suite struct BackgroundLayoutTests {
    @Test func contentAspectMatchesFramingKernelGeometry() {
        let content = CGSize(width: 100, height: 60)
        let style = BackgroundStyle(padding: 20)
        let layout = BackgroundLayoutSolver.layout(contentSize: content, style: style)
        #expect(layout.canvasSize == CGSize(width: 140, height: 100))
        #expect(layout.contentOrigin == CGPoint(x: 20, y: 20))
    }

    @Test func squareAspectGrowsNarrowSideOnly() {
        let layout = BackgroundLayoutSolver.layout(
            contentSize: CGSize(width: 100, height: 60),
            style: BackgroundStyle(padding: 10, aspect: .square))
        // Padded 120x80 grows to 120x120.
        #expect(layout.canvasSize == CGSize(width: 120, height: 120))
        #expect(layout.contentOrigin == CGPoint(x: 10, y: 30))
    }

    @Test func alignmentPlacesContentInSlack() {
        let style = BackgroundStyle(padding: 10, alignment: .topLeft, aspect: .square)
        let layout = BackgroundLayoutSolver.layout(contentSize: CGSize(width: 100, height: 60), style: style)
        #expect(layout.canvasSize == CGSize(width: 120, height: 120))
        #expect(layout.contentOrigin == CGPoint(x: 10, y: 10))
        let bottomRight = BackgroundLayoutSolver.layout(
            contentSize: CGSize(width: 100, height: 60),
            style: BackgroundStyle(padding: 10, alignment: .bottomRight, aspect: .square))
        #expect(bottomRight.contentOrigin == CGPoint(x: 10, y: 50))
    }

    @Test func wideAspectNeverCropsContent() {
        let layout = BackgroundLayoutSolver.layout(
            contentSize: CGSize(width: 60, height: 100),
            style: BackgroundStyle(padding: 10, aspect: .wide16x9))
        // Padded 80x120 is taller than 16:9: canvas widens to fit.
        #expect(abs(layout.canvasSize.width - 120 * 16 / 9) < 0.01)
        #expect(layout.canvasSize.height == 120)
        #expect(layout.contentOrigin.x >= 10)
    }

    @Test func alignmentFactorsCoverThreeByThreeGrid() {
        #expect(BackgroundAlignment.topLeft.horizontalFactor == 0)
        #expect(BackgroundAlignment.center.horizontalFactor == 0.5)
        #expect(BackgroundAlignment.bottomRight.horizontalFactor == 1)
        #expect(BackgroundAlignment.topRight.verticalFactor == 0)
        #expect(BackgroundAlignment.center.verticalFactor == 0.5)
        #expect(BackgroundAlignment.bottomLeft.verticalFactor == 1)
    }
}

@Suite struct AutoBalanceTests {
    @Test func centeredContentStaysCenteredWithLift() {
        // Opaque bounds centered in a 200x100 bitmap on a 400x300 canvas.
        let suggestion = AutoBalance.suggest(
            opaqueBounds: CGRect(x: 50, y: 25, width: 100, height: 50),
            contentSize: CGSize(width: 200, height: 100),
            canvasSize: CGSize(width: 400, height: 300))
        // Target center is (200, 150 - 6) = (200, 144); opaque center is
        // (100, 50); origin = (100, 94).
        #expect(suggestion.contentOrigin == CGPoint(x: 100, y: 94))
        // Padding: 12% of 50 = 6, clamped to the 16 minimum.
        #expect(suggestion.suggestedPadding == 16)
    }

    @Test func asymmetricTransparentContentBalancesVisibleRegion() {
        // Content sits in the bitmap's right half (transparent left):
        // balancing centers the visible region, not the bitmap.
        let suggestion = AutoBalance.suggest(
            opaqueBounds: CGRect(x: 120, y: 10, width: 70, height: 180),
            contentSize: CGSize(width: 200, height: 200),
            canvasSize: CGSize(width: 400, height: 400))
        // Opaque center (155, 100); target (200, 192); origin (45, 92).
        #expect(suggestion.contentOrigin == CGPoint(x: 45, y: 92))
        #expect(suggestion.suggestedPadding == 16)
    }

    @Test func paddingScalesWithContentAndClamps() {
        let small = AutoBalance.suggest(
            opaqueBounds: CGRect(x: 0, y: 0, width: 40, height: 40),
            contentSize: CGSize(width: 40, height: 40),
            canvasSize: CGSize(width: 200, height: 200))
        #expect(small.suggestedPadding == 16)
        let medium = AutoBalance.suggest(
            opaqueBounds: CGRect(x: 0, y: 0, width: 500, height: 500),
            contentSize: CGSize(width: 500, height: 500),
            canvasSize: CGSize(width: 1000, height: 1000))
        #expect(medium.suggestedPadding == 60)
        let huge = AutoBalance.suggest(
            opaqueBounds: CGRect(x: 0, y: 0, width: 2000, height: 2000),
            contentSize: CGSize(width: 2000, height: 2000),
            canvasSize: CGSize(width: 3000, height: 3000))
        #expect(huge.suggestedPadding == 160)
    }

    @Test func opaqueBoundsFindsTightBox() throws {
        let image = try #require(AutoBalanceFixtures.checkerWithTransparentCorner())
        let bounds = try #require(OpaqueBounds.of(image: image))
        // Opaque 16x16 block at canvas (16, 0) in a 32x16 image.
        #expect(bounds == CGRect(x: 16, y: 0, width: 16, height: 16))
    }

    @Test func opaqueBoundsReturnsNilForFullyTransparent() throws {
        let image = try #require(
            SyntheticCaptureImage.solid(
                width: 16, height: 16, red: 1, green: 1, blue: 1, alpha: 0))
        #expect(OpaqueBounds.of(image: image) == nil)
    }
}

enum AutoBalanceFixtures {
    /// 32x16 image: left half transparent, right half opaque red.
    static func checkerWithTransparentCorner() -> CGImage? {
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: 32, height: 16,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let red = CGColor(colorSpace: space, components: [1, 0, 0, 1])
        else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: 32, height: 16))
        context.setFillColor(red)
        context.fill(CGRect(x: 16, y: 0, width: 16, height: 16))
        return context.makeImage()
    }
}

@Suite struct WindowBackgroundBridgeTests {
    /// BGT-07: the editor background path renders post-capture window
    /// backgrounds through the same core as the basic path — identical
    /// pixels, not just a similar look.
    @Test func bridgeMatchesFramingKernelExactly() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 48, height: 32))
        let framing = WindowFraming(
            includeShadow: true,
            style: FramingStyle(
                padding: 16,
                background: .color(red: 0.2, green: 0.3, blue: 0.8, alpha: 1),
                contentCornerRadius: 8, shadowRadius: 12, shadowOpacity: 0.4, shadowOffsetY: 6))
        let framed = try #require(FramingRenderer.compose(base: base, style: framing.effectiveStyle))
        let style = WindowBackgroundBridge.style(from: framing, background: framing.effectiveStyle.background)
        let restyled = try #require(BackgroundRenderer.compose(content: base, style: style))
        let comparison = try #require(TestImageComparator.compare(framed, restyled, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(comparison.maxChannelDelta == 0)
    }

    @Test func bridgeMatchesTransparentFramingExactly() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 48, height: 32))
        let framing = WindowFraming(includeShadow: true, style: .transparentShadowed)
        let framed = try #require(FramingRenderer.compose(base: base, style: framing.effectiveStyle))
        let style = WindowBackgroundBridge.style(from: framing, background: .none)
        let restyled = try #require(BackgroundRenderer.compose(content: base, style: style))
        let comparison = try #require(TestImageComparator.compare(framed, restyled, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    @Test func bridgeWithoutShadowDropsShadow() {
        let framing = WindowFraming(includeShadow: false, style: .transparentShadowed)
        let style = WindowBackgroundBridge.style(from: framing, background: .none)
        #expect(style.shadowRadius == 0)
        #expect(style.shadowOpacity == 0)
        #expect(style.aspect == .content)
        #expect(style.alignment == .center)
    }

    @Test func bridgeResolvesCustomImageAsset() throws {
        let wallpaper = try #require(SyntheticCaptureImage.solid(width: 4, height: 4))
        let framing = WindowFraming(includeShadow: false)
        let style = WindowBackgroundBridge.style(
            from: framing, background: .image(wallpaper),
            customAsset: "assets/wallpaper.png")
        #expect(style.fill == .customImage(assetName: "assets/wallpaper.png"))
    }
}

@Suite struct BackgroundPresetTests {
    @Test func backgroundPresetRoundTripsThroughEnvelope() throws {
        let style = BackgroundStyle(
            fill: .library(designID: "linear-dusk"), padding: 64,
            alignment: .center, aspect: .square)
        let envelope = try BackgroundPresets.envelope(name: "Launch card", style: style)
        #expect(envelope.kind == "background.v1")
        #expect(BackgroundPresets.decode(envelope)?.style == style)
    }

    @Test func foreignAndCorruptEnvelopesDecodeToNil() {
        let foreign = PresetEnvelope(kind: "annotation-style.v1", name: "x", payload: Data("{}".utf8))
        #expect(BackgroundPresets.decode(foreign) == nil)
        let corrupt = PresetEnvelope(kind: "background.v1", name: "x", payload: Data("nope".utf8))
        #expect(BackgroundPresets.decode(corrupt) == nil)
    }
}

@Suite struct BackgroundOffsetTests {
    @Test func contentOffsetShiftsPlacementAndClampsToCanvas() {
        let content = CGSize(width: 100, height: 100)
        let plain = BackgroundStyle(padding: 50)
        let base = BackgroundLayoutSolver.layout(contentSize: content, style: plain)
        #expect(base.contentOrigin == CGPoint(x: 50, y: 50))

        let shifted = BackgroundLayoutSolver.layout(
            contentSize: content,
            style: BackgroundStyle(padding: 50, contentOffsetX: 20, contentOffsetY: -10))
        #expect(shifted.contentOrigin == CGPoint(x: 70, y: 40))

        // Offsets cannot push content off the canvas.
        let clamped = BackgroundLayoutSolver.layout(
            contentSize: content,
            style: BackgroundStyle(padding: 50, contentOffsetX: -500, contentOffsetY: 500))
        #expect(clamped.contentOrigin == CGPoint(x: 0, y: 100))
    }

    @Test func partialOffsetsAreIgnored() {
        // Only a full (x, y) pair takes effect; a lone axis restores
        // pure alignment so presets and documents stay deterministic.
        let layout = BackgroundLayoutSolver.layout(
            contentSize: CGSize(width: 100, height: 100),
            style: BackgroundStyle(padding: 50, contentOffsetX: 25))
        #expect(layout.contentOrigin == CGPoint(x: 50, y: 50))
    }
}
