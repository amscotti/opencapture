import CoreGraphics
import OCCore
import Testing

@Suite struct GeometryTests {
    @Test func scaleClampsInvalidInput() {
        #expect(OCScale(pixelsPerPoint: 0).pixelsPerPoint == 1)
        #expect(OCScale(pixelsPerPoint: -2).pixelsPerPoint == 1)
        #expect(OCScale(pixelsPerPoint: Double.nan).pixelsPerPoint == 1)
        #expect(OCScale(pixelsPerPoint: Double.infinity).pixelsPerPoint == 1)
        #expect(OCScale.retina.pixelsPerPoint == 2)
    }

    @Test func pixelSizeFromPoints() {
        let size = OCPixelSize(points: CGSize(width: 100, height: 50), scale: .retina)
        #expect(size.width == 200)
        #expect(size.height == 100)
    }

    @Test func pixelSizeRoundsOutward() {
        let size = OCPixelSize(width: 10.1, height: 9.0)
        let rounded = size.roundedOut
        #expect(rounded.width == 11)
        #expect(rounded.height == 9)
    }

    @Test func pointsPixelsRoundTrip() {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 150)
        let pixels = OCGeometry.pointsToPixels(rect, scale: .retina)
        #expect(pixels == CGRect(x: 20, y: 40, width: 600, height: 300))
        let back = OCGeometry.pixelsToPoints(pixels, scale: .retina)
        #expect(back == rect)
    }

    @Test func alignRectExpandsToWholePixels() {
        let aligned = OCGeometry.alignRectToPixels(CGRect(x: 10.2, y: 9.7, width: 100.1, height: 50.4))
        #expect(aligned.origin.x == 10)
        #expect(aligned.origin.y == 9)
        #expect(aligned.maxX == 111)
        #expect(aligned.maxY == 61)
    }

    @Test func displayFramePixelBounds() {
        let frame = OCDisplayFrame(
            displayID: 1,
            framePoints: CGRect(x: 0, y: 0, width: 1512, height: 982),
            scale: .retina
        )
        #expect(frame.framePixels == CGRect(x: 0, y: 0, width: 3024, height: 1964))
        #expect(frame.pixelBounds == frame.framePixels)
    }

    @Test func fractionalDisplayFrameAlignsOutward() {
        let frame = OCDisplayFrame(
            displayID: 2,
            framePoints: CGRect(x: 0.5, y: 0, width: 100, height: 100),
            scale: OCScale(pixelsPerPoint: 1.5)
        )
        // 0.5pt * 1.5 = 0.75px origin floors to 0; 150.75 max ceils to 151.
        #expect(frame.pixelBounds == CGRect(x: 0, y: 0, width: 151, height: 150))
    }

    @Test func invalidCaptureRectsRejected() {
        #expect(OCGeometry.isValidCaptureRect(CGRect(x: 0, y: 0, width: 10, height: 10)))
        // CGRect standardizes negative sizes at init, so only non-finite
        // values can make a rect invalid.
        #expect(OCGeometry.isValidCaptureRect(CGRect(x: 0, y: 0, width: -1, height: 10).standardized))
        #expect(!OCGeometry.isValidCaptureRect(CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)))
        #expect(!OCGeometry.isValidCaptureRect(CGRect(x: 0, y: 0, width: 10, height: CGFloat.infinity)))
        #expect(OCGeometry.isValidCaptureRect(CGRect(x: 0, y: 0, width: 0, height: 0)))
    }
}
