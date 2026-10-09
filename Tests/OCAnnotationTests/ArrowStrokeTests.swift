import CoreGraphics
import Foundation
import TestSupport
import Testing

@testable import OCAnnotation

@Suite struct ArrowStrokeTests {
    @Test func curvedHeadsFollowThePathTangentNotTheChord() throws {
        // Chord is vertical; control bows far right, so the tangent at
        // the end tip points down-left. A chord-oriented head would
        // point straight down.
        let arrow = ArrowObject(
            start: CodablePoint(x: 200, y: 320), end: CodablePoint(x: 200, y: 80),
            control: CodablePoint(x: 320, y: 200), style: .curved, color: .red, lineWidth: 8)
        let polygon = try #require(ArrowHeadGeometry.polygons(for: arrow).first)
        let tip = polygon[0]
        let baseMid = CGPoint(x: (polygon[1].x + polygon[2].x) / 2, y: (polygon[1].y + polygon[2].y) / 2)
        let axis = CGVector(dx: tip.x - baseMid.x, dy: tip.y - baseMid.y)
        let axisLength = max((axis.dx * axis.dx + axis.dy * axis.dy).squareRoot(), 0.001)
        // Tangent at the end of a quad curve is (end - control),
        // normalized: (-120, -120) -> (-0.707, -0.707) in document
        // space (document y grows down).
        let tangent = CGVector(dx: -0.70710678, dy: -0.70710678)
        let dot = abs(axis.dx / axisLength * tangent.dx + axis.dy / axisLength * tangent.dy)
        #expect(dot > 0.99, "ANN-02: curved head axis must follow the tangent, dot=\(dot)")
    }

    @Test func defaultBowIsSharedBetweenBoundsAndRenderer() throws {
        let start = CGPoint(x: 10, y: 100)
        let end = CGPoint(x: 110, y: 20)
        let control = ArrowHeadGeometry.defaultControl(start: start, end: end)
        // The bow is perpendicular to the chord at 20% of its length.
        let chord = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let toControl = CGVector(dx: control.x - (start.x + end.x) / 2, dy: control.y - (start.y + end.y) / 2)
        let dot = chord.dx * toControl.dx + chord.dy * toControl.dy
        #expect(abs(dot) < 0.001, "default bow must be perpendicular to the chord")
        let bowLength = (toControl.dx * toControl.dx + toControl.dy * toControl.dy).squareRoot()
        let chordLength = (chord.dx * chord.dx + chord.dy * chord.dy).squareRoot()
        #expect(abs(bowLength - chordLength * 0.2) < 0.001)
        // Curved bounds without an explicit control contain the bow.
        let arrow = ArrowObject(
            start: CodablePoint(start), end: CodablePoint(end), style: .curved)
        let bounds = try #require(ArrowHeadGeometry.paintedBounds(for: arrow))
        #expect(bounds.contains(control), "ANN-17: default bow must be inside painted bounds")
    }

    @Test func shaftCapDoesNotStickPastThePointedHead() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 400, height: 400, red: 1, green: 1, blue: 1))
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 200, y: 320), end: CodablePoint(x: 200, y: 80), lineWidth: 24))
        ]
        let image = try #require(AnnotationRenderer.render(document))
        let beyondTip = try #require(SyntheticCaptureImage.pixel(image, pointX: 200, pointY: 76))
        #expect(beyondTip.green > 200, "ANN-02: the rounded shaft must not protrude beyond the arrow tip")
    }

    @Test func thickHeadPastBaseEdgeExpandsWithoutClipping() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 400, height: 400, red: 1, green: 1, blue: 1))
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 2, y: 320), end: CodablePoint(x: 2, y: 80),
                    color: .red, lineWidth: 24))
        ]
        let extent = document.contentExtent
        #expect(extent.minX < -34, "ANN-17: the full painted head must contribute to canvas bounds")
        let image = try #require(AnnotationRenderer.render(document))
        let pixel = try #require(
            SyntheticCaptureImage.pixel(image, pointX: Int(-34 - extent.minX), pointY: Int(164 - extent.minY)))
        #expect(pixel.red > 200 && pixel.green < 100, "ANN-02: an expanded arrowhead must not be cropped")
    }

    @Test(arguments: ArrowStyleID.allCases, [4.0, 12.0, 24.0])
    func headRemainsWiderThanItsShaft(style: ArrowStyleID, width: Double) throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 400, height: 400, red: 1, green: 1, blue: 1))
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 200, y: 320), end: CodablePoint(x: 200, y: 80),
                    control: style == .curved ? CodablePoint(x: 200, y: 200) : nil,
                    style: style, color: .red, lineWidth: width))
        ]
        let image = try #require(AnnotationRenderer.render(document))
        let headPixel = try #require(
            SyntheticCaptureImage.pixel(
                image, pointX: 200 + Int(width * 1.5), pointY: 80 + Int(width * 3.5)))
        let shaftOutside = try #require(
            SyntheticCaptureImage.pixel(image, pointX: 200 + Int(width * 1.5), pointY: 290))
        #expect(headPixel.red > 200 && headPixel.green < 100, "ANN-02: a thicker arrow needs a proportionate head")
        #expect(shaftOutside.green > 200, "The head should widen without widening the shaft")
    }
}
