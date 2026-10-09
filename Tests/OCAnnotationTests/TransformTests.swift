import CoreGraphics
import Foundation
import OCAnnotation
import TestSupport
import Testing

@Suite struct ObjectTransformTests {
    @Test func rotateCWThenCCWIsIdentity() {
        let size = CGSize(width: 120, height: 80)
        let point = CGPoint(x: 30, y: 20)
        let rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        let rotatedPoint = ObjectTransforms.rotate90CW(point, in: size)
        let rotatedRect = ObjectTransforms.rotate90CW(rect, in: size)
        let swapped = CGSize(width: size.height, height: size.width)
        let back = ObjectTransforms.rotate90CCW(rotatedPoint, in: swapped)
        let backRect = ObjectTransforms.rotate90CCW(rotatedRect, in: swapped)
        #expect(abs(back.x - point.x) < 0.001 && abs(back.y - point.y) < 0.001)
        #expect(abs(backRect.minX - rect.minX) < 0.001 && abs(backRect.minY - rect.minY) < 0.001)
        #expect(abs(backRect.width - rect.width) < 0.001 && abs(backRect.height - rect.height) < 0.001)
    }

    @Test func rotateCWMapsCornersClockwise() {
        // Top-left-origin space: the top-left corner lands top-right.
        let size = CGSize(width: 100, height: 60)
        let corner = ObjectTransforms.rotate90CW(CGPoint(x: 0, y: 0), in: size)
        #expect(corner == CGPoint(x: 60, y: 0))
        let mapped = ObjectTransforms.rotate90CW(CGRect(x: 0, y: 0, width: 100, height: 60), in: size)
        #expect(mapped == CGRect(x: 0, y: 0, width: 60, height: 100))
    }

    @Test func flipsAreTheirOwnInverse() {
        let size = CGSize(width: 100, height: 60)
        let point = CGPoint(x: 30, y: 20)
        let rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        #expect(ObjectTransforms.flipHorizontal(ObjectTransforms.flipHorizontal(point, in: size), in: size) == point)
        #expect(ObjectTransforms.flipVertical(ObjectTransforms.flipVertical(point, in: size), in: size) == point)
        #expect(ObjectTransforms.flipHorizontal(ObjectTransforms.flipHorizontal(rect, in: size), in: size) == rect)
        #expect(ObjectTransforms.flipVertical(ObjectTransforms.flipVertical(rect, in: size), in: size) == rect)
    }

    @Test func scaleAppliesToGeometryAndSizes() {
        let object = AnnotationObject.text(
            id: UUID(),
            object: TextObject(
                text: "Hi", frame: CodableRect(CGRect(x: 10, y: 10, width: 100, height: 40)), fontSize: 24))
        let scaled = ObjectTransforms.scale(object, by: 0.5)
        guard case .text(_, let payload) = scaled else {
            Issue.record("expected text")
            return
        }
        #expect(payload.frame.cgRect == CGRect(x: 5, y: 5, width: 50, height: 20))
        #expect(payload.fontSize == 12)
    }

    @Test func obscureIntensityScalesWithResize() {
        let object = AnnotationObject.obscure(
            id: UUID(),
            object: ObscureObject(
                rect: CodableRect(CGRect(x: 0, y: 0, width: 40, height: 40)), effect: .blur, intensity: 12))
        let scaled = ObjectTransforms.scale(object, by: 2)
        guard case .obscure(_, let payload) = scaled else {
            Issue.record("expected obscure")
            return
        }
        #expect(payload.intensity == 24)
        #expect(payload.rect.cgRect == CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    @Test func unknownObjectsPassThroughTransforms() {
        let unknown = AnnotationObject.unknown(id: UUID(), type: "future", raw: [:])
        #expect(ObjectTransforms.scale(unknown, by: 2) == unknown)
        #expect(ObjectTransforms.shift(unknown, by: CGVector(dx: 1, dy: 1)) == unknown)
        #expect(
            ObjectTransforms.reorient(unknown, .rotate90CW, in: CGSize(width: 10, height: 10)) == unknown)
    }

    @Test func pencilSmoothingKeepsEndpointsAndAddsPoints() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 10)]
        let smoothed = PencilSmoothing.smooth(points, passes: 1)
        #expect(smoothed.first == points.first)
        #expect(smoothed.last == points.last)
        #expect(smoothed.count > points.count)
        // Short strokes pass through untouched.
        #expect(PencilSmoothing.smooth([CGPoint(x: 1, y: 1)]) == [CGPoint(x: 1, y: 1)])
    }

    @Test func pencilSmoothingIsDeterministic() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 7, y: 3), CGPoint(x: 14, y: 9), CGPoint(x: 21, y: 9)]
        #expect(PencilSmoothing.smooth(points) == PencilSmoothing.smooth(points))
    }

    @Test func resizeRejectsDegenerateTargets() throws {
        let document = try AnnotationFixtures.document()
        #expect(DocumentEdits.resize(document, to: CGSize(width: 0, height: 40)) == nil)
        #expect(DocumentEdits.resize(document, to: CGSize(width: -10, height: 40)) == nil)
    }

    @Test func resizeHalvesRetinaDimensionsExactly() throws {
        let document = try AnnotationFixtures.document(width: 200, height: 100)
        let resize = try #require(DocumentEdits.resize(document, to: CGSize(width: 100, height: 50)))
        var mutable = document
        try resize.apply(to: &mutable)
        #expect(mutable.baseImage.width == 100)
        #expect(mutable.baseImage.height == 50)
        #expect(mutable.canvas.cropRect.cgRect == CGRect(x: 0, y: 0, width: 100, height: 50))
    }

    @Test func cropDetectsExpandFillOutsideBase() throws {
        let base = try AnnotationFixtures.solidBase(red: 0, green: 0, blue: 1)
        let document = AnnotationDocument(baseImage: base)
        let crop = try #require(DocumentEdits.crop(document, to: CGRect(x: -10, y: -10, width: 140, height: 100)))
        var mutable = document
        try crop.apply(to: &mutable)
        // Solid blue edges quantize back to (near) blue.
        #expect(mutable.canvas.expandFill.blue > 0.9)
        #expect(mutable.canvas.expandFill.red < 0.1)
    }

    @Test func cropKeepsFillWhenInsideBase() throws {
        let document = try AnnotationFixtures.document()
        let crop = try #require(DocumentEdits.crop(document, to: CGRect(x: 10, y: 10, width: 50, height: 50)))
        #expect(crop.after.expandFill == document.canvas.expandFill)
    }

    @Test func cropRejectsEmptyRects() throws {
        let document = try AnnotationFixtures.document()
        #expect(DocumentEdits.crop(document, to: CGRect(x: 10, y: 10, width: 0, height: 50)) == nil)
    }

    @Test func zmoveFrontBackForwardBackward() throws {
        var document = try AnnotationFixtures.document()
        let ids = [UUID(), UUID(), UUID()]
        document.objects = ids.map {
            AnnotationObject.line(
                id: $0,
                object: LineObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 1, y: 1)))
        }
        let toFront = try #require(DocumentEdits.move(document, id: ids[0], .front))
        #expect(toFront.after == [ids[1], ids[2], ids[0]])
        let toBack = try #require(DocumentEdits.move(document, id: ids[2], .back))
        #expect(toBack.after == [ids[2], ids[0], ids[1]])
        let forward = try #require(DocumentEdits.move(document, id: ids[0], .forward))
        #expect(forward.after == [ids[1], ids[0], ids[2]])
        let backward = try #require(DocumentEdits.move(document, id: ids[2], .backward))
        #expect(backward.after == [ids[0], ids[2], ids[1]])
        #expect(DocumentEdits.move(document, id: ids[0], .backward) == nil)
        #expect(DocumentEdits.move(document, id: UUID(), .front) == nil)
    }
}

/// The raster kernel and the geometry kernel must agree on rotation
/// direction: after a CW turn, the red quadrant (top-left) sits
/// top-right — exactly where the geometry maps the top-left corner.
@Suite struct ReorientAgreementTests {
    @Test func rasterCWMatchesGeometryCW() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 48))
        let rotated = try #require(AnnotationRaster.reorient(card, .rotate90CW))
        #expect(rotated.width == 48 && rotated.height == 64)
        let corner = ObjectTransforms.rotate90CW(CGPoint(x: 0, y: 0), in: CGSize(width: 64, height: 48))
        #expect(corner == CGPoint(x: 48, y: 0))
        // Red (old top-left) now occupies the top-right quadrant.
        let red = try #require(SyntheticCaptureImage.pixel(rotated, pointX: 40, pointY: 8))
        #expect(red.red > 200 && red.green < 60 && red.blue < 60)
        let green = try #require(SyntheticCaptureImage.pixel(rotated, pointX: 40, pointY: 56))
        #expect(green.green > 200 && green.red < 60)
    }

    @Test func rasterCCWMatchesGeometryCCW() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 48))
        let rotated = try #require(AnnotationRaster.reorient(card, .rotate90CCW))
        #expect(rotated.width == 48 && rotated.height == 64)
        let corner = ObjectTransforms.rotate90CCW(CGPoint(x: 0, y: 0), in: CGSize(width: 64, height: 48))
        #expect(corner == CGPoint(x: 0, y: 64))
        // Red (old top-left) now occupies the bottom-left quadrant.
        let red = try #require(SyntheticCaptureImage.pixel(rotated, pointX: 8, pointY: 56))
        #expect(red.red > 200 && red.green < 60 && red.blue < 60)
    }

    @Test func rasterFlipsMatchGeometryFlips() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 48))
        let flippedH = try #require(AnnotationRaster.reorient(card, .flipHorizontal))
        let redH = try #require(SyntheticCaptureImage.pixel(flippedH, pointX: 56, pointY: 8))
        #expect(redH.red > 200 && redH.green < 60)
        let flippedV = try #require(AnnotationRaster.reorient(card, .flipVertical))
        let redV = try #require(SyntheticCaptureImage.pixel(flippedV, pointX: 8, pointY: 40))
        #expect(redV.red > 200 && redV.green < 60)
    }
}
