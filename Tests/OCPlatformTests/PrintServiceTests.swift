import CoreGraphics
import Foundation
import Testing

@testable import OCPlatform

@Suite struct PrintImageViewTests {
    @Test @MainActor func drawnRectTopAlignsShortImagesAndPartialLastPages() {
        let spec = PrintPageSpec(pageWidthPoints: 612, pageHeightPoints: 792, marginPoints: 36, overlapPoints: 24)
        let shortPage = PrintPage(
            sourceRect: CGRect(x: 0, y: 0, width: 540, height: 200),
            destRect: CGRect(x: 36, y: 36, width: 540, height: 200))
        let drawn = PrintImageView.drawnRect(for: shortPage, spec: spec)
        #expect(drawn.origin.x == 36)
        #expect(drawn.width == 540)
        #expect(drawn.height == 200)
        // Top-aligned in unflipped view: maxY == pageHeight - margin == 756.
        #expect(drawn.maxY == 756)
        #expect(drawn.origin.y == 556)
    }
}
