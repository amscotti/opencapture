import CoreGraphics
import Foundation
import ImageIO
import OCAnnotation
import TestSupport
import Testing

@Suite struct AnnotationRendererTests {
    @Test func renderWithoutObjectsReproducesBase() throws {
        let document = try AnnotationFixtures.document()
        let rendered = try #require(AnnotationRenderer.render(document))
        let comparison = try #require(
            TestImageComparator.compare(
                rendered, document.baseImage, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    @Test func renderIsDeterministicAcrossRuns() throws {
        var document = try AnnotationFixtures.document()
        document.objects = [
            AnnotationFixtures.arrow(),
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .ellipse, rect: CodableRect(CGRect(x: 20, y: 20, width: 60, height: 30)))),
            .text(
                id: UUID(),
                object: TextObject(text: "Hello", frame: CodableRect(CGRect(x: 10, y: 10, width: 100, height: 30)))),
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 70, y: 50, width: 30, height: 20)), effect: .pixelate, intensity: 6)),
        ]
        let first = try #require(AnnotationRenderer.render(document))
        let second = try #require(AnnotationRenderer.render(document))
        let comparison = try #require(TestImageComparator.compare(first, second, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(comparison.maxChannelDelta == 0)
    }

    /// The redaction guarantee: two bases differing only under an
    /// opaque mask flatten to identical outputs — including edge
    /// pixels, with no pristine data reachable in the artifact.
    @Test func opaqueFillHidesUnderlyingDifferencesExactly() throws {
        let white = try AnnotationFixtures.solidBase(red: 1, green: 1, blue: 1)
        let mask = CGRect(x: 30, y: 20, width: 60, height: 40)
        // Second base differs from the first ONLY under the mask.
        let altered = try #require(
            MaskedFixture.base(
                width: 120, height: 80, mask: mask, paint: MaskedFixture.Paint(red: 0, green: 0, blue: 0)))
        var first = AnnotationDocument(baseImage: white)
        first.objects = [AnnotationFixtures.opaqueFill(rect: mask)]
        var second = AnnotationDocument(baseImage: altered)
        second.objects = [AnnotationFixtures.opaqueFill(rect: mask)]
        let renderedFirst = try #require(AnnotationRenderer.render(first))
        let renderedSecond = try #require(AnnotationRenderer.render(second))
        // Sanity: the unmasked bases really differ under the mask.
        let sanity = try #require(TestImageComparator.compare(white, altered, tolerance: 0))
        #expect(sanity.differingPixelFraction > 0.2)
        let comparison = try #require(TestImageComparator.compare(renderedFirst, renderedSecond, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(comparison.maxChannelDelta == 0)
        // The masked region is fully opaque fill, edge pixels included.
        for point in [CGPoint(x: 30, y: 20), CGPoint(x: 89, y: 59), CGPoint(x: 60, y: 40)] {
            let pixel = try #require(
                SyntheticCaptureImage.pixel(
                    renderedFirst, pointX: Int(point.x), pointY: Int(point.y)))
            #expect(pixel.red == 0 && pixel.green == 0 && pixel.blue == 0)
            #expect(pixel.alpha == 255)
        }
    }

    @Test func opaqueFillStaysSolidAfterResize() throws {
        let white = try AnnotationFixtures.solidBase(red: 1, green: 1, blue: 1)
        var document = AnnotationDocument(baseImage: white)
        document.objects = [AnnotationFixtures.opaqueFill(rect: CGRect(x: 30, y: 20, width: 60, height: 40))]
        let resize = try #require(DocumentEdits.resize(document, to: CGSize(width: 60, height: 40)))
        var mutable = document
        try resize.apply(to: &mutable)
        let rendered = try #require(AnnotationRenderer.render(mutable))
        // Scaled mask is (15,10,30,20): interior pixels stay solid.
        let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 25, pointY: 15))
        #expect(pixel.red == 0 && pixel.green == 0 && pixel.blue == 0 && pixel.alpha == 255)
    }

    @Test func opaqueFillForcesAlphaEvenFromTranslucentColor() throws {
        let base = try AnnotationFixtures.solidBase()
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 10, y: 10, width: 20, height: 20)),
                    effect: .opaqueFill, fill: AnnotationColor(red: 0, green: 0, blue: 0, alpha: 0.1)))
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 15, pointY: 15))
        #expect(pixel.alpha == 255)
        #expect(pixel.red == 0 && pixel.green == 0 && pixel.blue == 0)
    }

    @Test func pixelateAndBlurAreVisualEffectsNotRedaction() throws {
        // Pixelate/blur outputs must differ from the source (they do
        // something visible) but carry no identity guarantee: this test
        // pins that they visibly alter the region. A gradient base has
        // no solid cells for the effects to hide in.
        let base = try #require(TestGradient.render(pixelWidth: 120, pixelHeight: 80))
        for effect in [ObscureEffect.pixelate, ObscureEffect.blur] {
            var document = AnnotationDocument(baseImage: base)
            document.objects = [
                .obscure(
                    id: UUID(),
                    object: ObscureObject(
                        rect: CodableRect(CGRect(x: 10, y: 10, width: 100, height: 60)),
                        effect: effect, intensity: 6))
            ]
            let rendered = try #require(AnnotationRenderer.render(document))
            let comparison = try #require(TestImageComparator.compare(rendered, base, tolerance: 0))
            #expect(comparison.differingPixelFraction > 0.1, "effect \(effect) left no visible mark")
        }
    }

    @Test func textReadsUprightInFrame() throws {
        // "T" is top-heavy: an upright render puts more ink rows in the
        // frame's top half than its bottom half. A flipped render would
        // invert that ratio.
        let base = try AnnotationFixtures.solidBase()
        var document = AnnotationDocument(baseImage: base)
        let frame = CGRect(x: 10, y: 10, width: 100, height: 60)
        document.objects = [
            .text(
                id: UUID(),
                object: TextObject(
                    text: "T", frame: CodableRect(frame), style: .title, fontSize: 44, color: .black))
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        var topInk = 0
        var bottomInk = 0
        for row in Int(frame.minY)..<Int(frame.maxY) {
            for column in Int(frame.minX)..<Int(frame.maxX) {
                let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: column, pointY: row))
                if pixel.red < 128 {
                    if row < Int(frame.midY) {
                        topInk += 1
                    } else {
                        bottomInk += 1
                    }
                }
            }
        }
        #expect(topInk > 0)
        #expect(topInk > bottomInk)
    }

    @Test func cropCutsBaseButKeepsOutsideObjects() throws {
        var document = try AnnotationFixtures.document()
        document.canvas = CanvasState(cropRect: CodableRect(CGRect(x: 0, y: 0, width: 60, height: 40)))
        document.objects = [
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .filledRectangle,
                    rect: CodableRect(CGRect(x: 80, y: 50, width: 20, height: 20)),
                    color: .red, lineWidth: 0))
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        // Extent unions crop and object: 100x70.
        #expect(rendered.width == 100)
        #expect(rendered.height == 70)
        // The object past the crop edge rendered (auto-expand).
        let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 90, pointY: 60))
        #expect(pixel.red > 200)
    }

    @Test func counterRendersAboveOverlappingShape() throws {
        var document = try AnnotationFixtures.document()
        document.objects = [
            AnnotationFixtures.counter(number: 1, center: CGPoint(x: 60, y: 40)),
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .filledRectangle,
                    rect: CodableRect(CGRect(x: 30, y: 10, width: 60, height: 60)),
                    color: .blue, lineWidth: 0)),
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        // Inside the badge but below the number glyph: red badge, not
        // the blue shape drawn later in array order.
        let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 60, pointY: 56))
        #expect(pixel.red > 150)
        #expect(pixel.blue < 150)
    }

    @Test func spotlightDimsOutsideAndKeepsInside() throws {
        let base = try AnnotationFixtures.solidBase(red: 1, green: 1, blue: 1)
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .spotlight(
                id: UUID(),
                object: SpotlightObject(
                    rect: CodableRect(CGRect(x: 40, y: 20, width: 40, height: 40)),
                    cornerRadius: 4, dimAlpha: 0.5))
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        let outside = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 5, pointY: 5))
        #expect(outside.red < 200)
        let inside = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 60, pointY: 40))
        #expect(inside.red > 240)
    }

    @Test func regionTileMatchesFullRenderCrop() throws {
        var document = try AnnotationFixtures.document()
        document.objects = [AnnotationFixtures.arrow()]
        let full = try #require(AnnotationRenderer.render(document))
        let region = CGRect(x: 20, y: 10, width: 40, height: 30)
        let tile = try #require(AnnotationRenderer.render(document, region: region))
        #expect(tile.width == 40)
        #expect(tile.height == 30)
        // Every tile pixel equals the full render's pixel at the offset.
        for (column, row) in [(0, 0), (39, 0), (0, 29), (39, 29), (20, 15)] {
            let tilePixel = try #require(SyntheticCaptureImage.pixel(tile, pointX: column, pointY: row))
            let fullPixel = try #require(
                SyntheticCaptureImage.pixel(
                    full, pointX: column + Int(region.minX), pointY: row + Int(region.minY)))
            #expect(tilePixel == fullPixel, "mismatch at tile (\(column), \(row))")
        }
    }

    @Test func arrowStylesAllRenderVisibleMarks() throws {
        let base = try AnnotationFixtures.solidBase()
        for style in ArrowStyleID.allCases {
            var document = AnnotationDocument(baseImage: base)
            document.objects = [
                .arrow(
                    id: UUID(),
                    object: ArrowObject(
                        start: CodablePoint(x: 10, y: 40), end: CodablePoint(x: 110, y: 40),
                        control: style == .curved ? CodablePoint(x: 60, y: 10) : nil,
                        style: style, color: .red, lineWidth: 4))
            ]
            let rendered = try #require(AnnotationRenderer.render(document))
            let comparison = try #require(TestImageComparator.compare(rendered, base, tolerance: 0))
            #expect(comparison.differingPixelFraction > 0.001, "style \(style) left no mark")
        }
    }

    @Test func textStylesAllRenderVisibleMarks() throws {
        let base = try AnnotationFixtures.solidBase()
        for style in TextStyleID.allCases {
            var document = AnnotationDocument(baseImage: base)
            let spec = AnnotationDefaults.textSpec(style)
            document.objects = [
                .text(
                    id: UUID(),
                    object: TextObject(
                        text: "Ag", frame: CodableRect(CGRect(x: 10, y: 10, width: 100, height: 60)),
                        style: style, fontSize: spec.fontSize, color: style == .marker ? .white : .black))
            ]
            let rendered = try #require(AnnotationRenderer.render(document))
            let comparison = try #require(TestImageComparator.compare(rendered, base, tolerance: 0))
            #expect(comparison.differingPixelFraction > 0.0005, "style \(style) left no mark")
        }
    }

    @Test func defaultsCoverEveryStyleID() {
        for style in ArrowStyleID.allCases {
            #expect(AnnotationDefaults.arrowSpecs[style] != nil)
        }
        for style in TextStyleID.allCases {
            #expect(AnnotationDefaults.textSpecs[style] != nil)
        }
        for style in CounterStyleID.allCases {
            #expect(AnnotationDefaults.counterSpecs[style] != nil)
        }
    }
}

@Suite struct EveryObjectTypeTests {
    /// Exercises the grouped draw/transform dispatch with one object of
    /// every type: a misrouted group would hit the unreachable trap.
    static func everyType() -> [AnnotationObject] {
        let tiny = CodableRect(CGRect(x: 0, y: 0, width: 8, height: 8))
        return [
            .arrow(
                id: UUID(),
                object: ArrowObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 8, y: 8))),
            .line(
                id: UUID(),
                object: LineObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 8, y: 8))),
            .shape(id: UUID(), object: ShapeObject(kind: .rectangle, rect: tiny)),
            .pencil(
                id: UUID(),
                object: PencilObject(points: [CodablePoint(x: 0, y: 0), CodablePoint(x: 8, y: 8)])),
            .highlighter(id: UUID(), object: HighlighterObject(rect: tiny)),
            .text(id: UUID(), object: TextObject(text: "T", frame: tiny)),
            .counter(id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 4, y: 4))),
            .spotlight(id: UUID(), object: SpotlightObject(rect: tiny)),
            .obscure(id: UUID(), object: ObscureObject(rect: tiny, effect: .pixelate)),
            .image(id: UUID(), object: ImageObject(assetName: "assets/missing.png", rect: tiny)),
            .unknown(id: UUID(), type: "future", raw: [:]),
        ]
    }

    @Test func renderDrawsEveryObjectType() throws {
        var document = try AnnotationFixtures.document()
        document.objects = Self.everyType()
        #expect(AnnotationRenderer.render(document) != nil)
    }

    @Test func transformsCoverEveryObjectType() {
        let size = CGSize(width: 120, height: 80)
        for object in Self.everyType() {
            #expect(ObjectTransforms.scale(object, by: 2).id == object.id)
            #expect(ObjectTransforms.shift(object, by: CGVector(dx: 1, dy: 1)).id == object.id)
            #expect(ObjectTransforms.reorient(object, .rotate90CW, in: size).id == object.id)
        }
    }

    @Test func nonRGBBaseImagesRenderAndEnforceOpaqueFillRedaction() throws {
        let graySpace = CGColorSpaceCreateDeviceGray()
        let cmykSpace = CGColorSpaceCreateDeviceCMYK()
        let grayBase = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.makeImage())
        let cmykBase = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: cmykSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.makeImage())
        // Indexed-like GIF roundtrip via ImageIO from a 16x16 image.
        let src = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let gifMutable = NSMutableData()
        let gifDest = try #require(
            CGImageDestinationCreateWithData(gifMutable, "com.compuserve.gif" as CFString, 1, nil))
        CGImageDestinationAddImage(gifDest, src, nil)
        #expect(CGImageDestinationFinalize(gifDest))
        let gifImage = try #require(AnnotationRaster.image(from: gifMutable as Data))

        for base in [grayBase, cmykBase, gifImage] {
            var document = AnnotationDocument(baseImage: base)
            document.objects = [
                .obscure(
                    id: UUID(),
                    object: ObscureObject(
                        rect: CodableRect(CGRect(x: 16, y: 16, width: 24, height: 24)),
                        effect: .opaqueFill,
                        fill: AnnotationColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 0.2)))
            ]
            let rendered = try #require(AnnotationRenderer.render(document))
            let redacted = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 28, pointY: 28))
            #expect(redacted.alpha == 255)
            #expect(redacted.red > 200 && redacted.green < 50 && redacted.blue < 50)
        }
    }
}
