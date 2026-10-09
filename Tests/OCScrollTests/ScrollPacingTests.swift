import OCCore
import OCScroll
import Testing

@Suite struct ScrollPacingTests {
    @Test func tinyAndRetinaViewportsPreserveMinimumOverlap() throws {
        let limits = ScrollLimits()
        for viewport in [64.0, 80, 96, 128, 640] {
            for scale in [1.0, 2] {
                for speed in [0.25, 0.5, 1, 2, 4] {
                    let step = try ScrollPacing.stepPixels(
                        viewportPoints: viewport, pixelsPerPoint: scale, speed: speed)
                    #expect(step >= limits.minNewContentPixels)
                    #expect(Int(viewport * scale) - step >= limits.minOverlapPixels, "CAP-04: no zero-overlap step")
                }
            }
        }
    }

    @Test func speedChangesPostedDistance() throws {
        let slow = try ScrollPacing.stepPixels(viewportPoints: 800, pixelsPerPoint: 2, speed: 0.5)
        let normal = try ScrollPacing.stepPixels(viewportPoints: 800, pixelsPerPoint: 2, speed: 1)
        let fast = try ScrollPacing.stepPixels(viewportPoints: 800, pixelsPerPoint: 2, speed: 2)
        #expect(slow < normal)
        #expect(normal < fast)
        #expect(fast <= 1600 - ScrollLimits().minOverlapPixels)
    }

    @Test func invalidOrInsufficientViewportsFailBeforePosting() {
        for size in [0.0, -1, .nan, .infinity, 47] {
            #expect(throws: OCError.self) {
                try ScrollPacing.stepPixels(viewportPoints: size, pixelsPerPoint: 1, speed: 1)
            }
        }
    }
}
