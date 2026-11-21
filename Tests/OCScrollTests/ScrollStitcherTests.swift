import CoreGraphics
import Foundation
import OCCore
import OCScroll
import TestSupport
import Testing

@Suite struct ScrollStitcherTests {
    private static let width = 160
    private static let frameLength = 200

    @Test func verticalStitchIsPixelExact() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 650))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        for offset in [0, 150, 300, 450] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            _ = try stitcher.append(frame)
        }
        let result = try stitcher.render()
        #expect(result.frameCount == 4)
        #expect(result.image.width == Self.width)
        #expect(result.image.height == 650)
        let expected = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: 650, axis: .vertical))
        let comparison = try #require(TestImageComparator.compare(result.image, expected, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    @Test func horizontalStitchIsPixelExact() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: 650, height: Self.width))
        var stitcher = ScrollStitcher(axis: .horizontal, limits: ScrollLimits())
        for offset in [0, 150, 300, 450] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .horizontal))
            _ = try stitcher.append(frame)
        }
        let result = try stitcher.render()
        #expect(result.image.width == 650)
        #expect(result.image.height == Self.width)
        let expected = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: 650, axis: .horizontal))
        let comparison = try #require(TestImageComparator.compare(result.image, expected, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    @Test func textStitchJoinsAtLineBoundaries() throws {
        let page = try #require(ScrollFixtures.textPage(width: Self.width, height: 500))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        for offset in [0, 150, 300] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            _ = try stitcher.append(frame)
        }
        let result = try stitcher.render()
        #expect(result.image.height == 500)
        let expected = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: 500, axis: .vertical))
        let comparison = try #require(TestImageComparator.compare(result.image, expected, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(result.meanConfidence > 0.99)
    }

    @Test func stickyHeaderAppearsOnce() throws {
        let page = try #require(ScrollFixtures.textPage(width: Self.width, height: 460))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        for offset in [0, 60, 120, 180, 240, 260] {
            let raw = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            let frame = try #require(ScrollFixtures.withHeader(raw, rows: 40))
            _ = try stitcher.append(frame)
        }
        let result = try stitcher.render()
        // 200 + 60 × 4 + 20: the header never duplicates.
        #expect(result.image.height == 460)
    }

    @Test func identicalFrameIsNoProgress() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 400))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        let frame = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(frame)
        do {
            _ = try stitcher.append(frame)
            Issue.record("expected scrollNoProgress")
        } catch let error as OCError {
            #expect(error.code == .scrollNoProgress)
        }
        #expect(stitcher.frameCount == 1)
    }

    @Test func sizeChangeIsCleanNoOverlap() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 400))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        let frame = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(frame)
        let resized = try #require(ScrollFixtures.texturedPage(width: Self.width, height: Self.frameLength - 10))
        do {
            _ = try stitcher.append(resized)
            Issue.record("expected scrollNoOverlap")
        } catch let error as OCError {
            #expect(error.code == .scrollNoOverlap)
        }
        #expect(stitcher.frameCount == 1)
    }

    @Test func occlusionTripsSeamMismatch() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 600))
        var stitcher = ScrollStitcher(
            axis: .vertical, limits: ScrollLimits(minSeamHalfAgreement: 0.90))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(previous)
        let raw = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        // A left-half +40 perturbation: the whole overlap scores
        // ~20 (passes), the left half scores ~40 (trips the 0.90
        // half gate at 25.5).
        let occluded = try #require(ScrollFixtures.perturbLeftHalf(raw, delta: 40))
        do {
            _ = try stitcher.append(occluded)
            Issue.record("expected scrollSeamMismatch")
        } catch let error as OCError {
            #expect(error.code == .scrollSeamMismatch)
        }
        #expect(stitcher.frameCount == 1)
    }

    @Test func unrelatedFrameIsCleanNoOverlap() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 400))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        let frame = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(frame)
        // Equal size but unrelated content: a content mismatch, not a
        // size change.
        let recut = try #require(
            ScrollFixtures.pixelImage(width: Self.width, height: Self.frameLength) { column, row in
                let value = UInt8((column &* 11 &+ row &* 29) & 0xFF)
                return FixturePixel(gray: value)
            })
        do {
            _ = try stitcher.append(recut)
            Issue.record("expected scrollNoOverlap")
        } catch let error as OCError {
            #expect(error.code == .scrollNoOverlap)
        }
    }

    @Test func frameCapAbortsCleanly() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 800))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits(maxFrames: 2))
        for offset in [0, 150] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            _ = try stitcher.append(frame)
        }
        let third = try #require(
            ScrollFixtures.frame(of: page, offset: 300, length: Self.frameLength, axis: .vertical))
        do {
            _ = try stitcher.append(third)
            Issue.record("expected scrollBoundsExceeded")
        } catch let error as OCError {
            #expect(error.code == .scrollBoundsExceeded)
        }
        #expect(stitcher.frameCount == 2)
    }

    @Test func lengthCapAbortsWithoutFullAllocation() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 800))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits(maxLongEdgePixels: 300))
        let first = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(first)
        let second = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        // Projected length 350 exceeds the cap: the throw happens
        // before any raster for the oversized output is allocated.
        do {
            _ = try stitcher.append(second)
            Issue.record("expected scrollBoundsExceeded")
        } catch let error as OCError {
            #expect(error.code == .scrollBoundsExceeded)
        }
        #expect(stitcher.progress.lengthPixels == Self.frameLength)
    }

    @Test func warningFlagFiresPastThreshold() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 800))
        var stitcher = ScrollStitcher(
            axis: .vertical, limits: ScrollLimits(warnLongEdgePixels: 250))
        for offset in [0, 150] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            let progress = try stitcher.append(frame)
            if offset == 0 {
                #expect(!progress.warned)
            } else {
                #expect(progress.warned)
            }
        }
    }

    @Test func driftOverflowAbortsCleanly() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 600))
        var stitcher = ScrollStitcher(
            axis: .vertical, limits: ScrollLimits(maxDriftPixels: 8, maxTotalDriftPixels: 4))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        _ = try stitcher.append(previous)
        let raw = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        let drifted = try #require(ScrollFixtures.shifted(raw, deltaX: 6))
        do {
            _ = try stitcher.append(drifted)
            Issue.record("expected scrollSeamMismatch")
        } catch let error as OCError {
            #expect(error.code == .scrollSeamMismatch)
        }
    }

    @Test func renderWithNoFramesFailsCleanly() throws {
        let stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        do {
            _ = try stitcher.render()
            Issue.record("expected scrollNoProgress")
        } catch let error as OCError {
            #expect(error.code == .scrollNoProgress)
        }
    }

    @Test func renderPreservesDisplayP3ColorProfile() throws {
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 350, space: displayP3))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        for offset in [0, 150] {
            let frame = try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
            _ = try stitcher.append(frame)
        }
        let result = try stitcher.render()
        #expect(OCColorPolicy.classify(result.image.colorSpace) == .displayP3)
    }
}
