import CoreGraphics
import Foundation
import OCCore
import OCScroll
import Testing

@Suite struct ScrollDriftTieTests {
    @Test func fixedWindowCornersDoNotBiasTheContentTransform() throws {
        let previous = try cornerFrame(offset: 0)
        let next = try cornerFrame(offset: 64)
        let match = try #require(
            ScrollOverlap.match(
                previous: previous, next: next, axis: .vertical, limits: ScrollLimits(), expectedShiftPixels: 64))
        #expect(match.overlapPixels == 192, "CAP-04: fixed chrome must not change the content shift")
        #expect(match.driftPixels == 0)
        #expect(
            match.halfAgreement >= ScrollLimits().minSeamHalfAgreement,
            "Quality is still checked across the full seam")
    }

    @Test func horizontalUniformRowsDoNotInventLateralDrift() throws {
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        for index in 0..<12 {
            let image = try frame(offset: index * 64)
            _ = try stitcher.append(image, expectedShiftPixels: 64)
        }
        let result = try stitcher.render()
        #expect(result.image.width == 240, "CAP-04: equally good lateral offsets must prefer zero drift")
        #expect(result.image.height == 256 + 11 * 64)
        #expect(result.frameCount == 12)
    }

    private func frame(offset: Int) throws -> CGImage {
        var random = FixtureLCG(state: 0xBADD)
        let rows = (0..<128).map { _ in UInt8(16 + random.next(bound: 224)) }
        let page = try #require(
            ScrollFixtures.pixelImage(width: 240, height: 2048) { _, row in
                FixturePixel(gray: rows[row / 16])
            })
        return try #require(ScrollFixtures.frame(of: page, offset: offset, length: 256, axis: .vertical))
    }

    private func cornerFrame(offset: Int) throws -> CGImage {
        var random = FixtureLCG(state: 0xBADD)
        let rows = (0..<128).map { _ in UInt8(16 + random.next(bound: 224)) }
        return try #require(
            ScrollFixtures.pixelImage(width: 240, height: 256) { column, row in
                if row >= 232 && (column < 20 || column >= 220) { return FixturePixel(gray: 24) }
                return FixturePixel(gray: rows[(offset + row) / 16])
            })
    }
}
