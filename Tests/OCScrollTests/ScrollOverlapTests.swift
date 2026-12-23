import CoreGraphics
import Foundation
import OCScroll
import Testing

@Suite struct ScrollLimitsTests {
    @Test func warningOverrideClampsToHardCap() {
        let limits = ScrollLimits(maxLongEdgePixels: 1000, warnLongEdgePixels: 500)
        #expect(limits.clampedWarningOverride(nil) == 500)
        #expect(limits.clampedWarningOverride(0) == 500)
        #expect(limits.clampedWarningOverride(-4) == 500)
        #expect(limits.clampedWarningOverride(750) == 750)
        #expect(limits.clampedWarningOverride(1000) == 1000)
        #expect(limits.clampedWarningOverride(5000) == 1000)
    }
}

@Suite struct ScrollOverlapTests {
    private static let width = 160
    private static let frameLength = 200

    @Test func texturedOverlapMatchesExactly() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 600))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: next, axis: .vertical, limits: ScrollLimits()))
        #expect(match.overlapPixels == 50)
        #expect(match.driftPixels == 0)
        #expect(match.agreement > 0.99)
    }

    @Test func textOverlapMatchesExactly() throws {
        let page = try #require(ScrollFixtures.textPage(width: Self.width, height: 600))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: next, axis: .vertical, limits: ScrollLimits()))
        #expect(match.overlapPixels == 50)
        #expect(match.driftPixels == 0)
    }

    @Test func horizontalOverlapMatchesExactly() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: 600, height: Self.width))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .horizontal))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .horizontal))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: next, axis: .horizontal, limits: ScrollLimits()))
        #expect(match.overlapPixels == 50)
        #expect(match.driftPixels == 0)
    }

    @Test func driftIsMeasured() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 600))
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let aligned = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        let drifted = try #require(ScrollFixtures.shifted(aligned, deltaX: 3))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: drifted, axis: .vertical, limits: ScrollLimits()))
        #expect(match.overlapPixels == 50)
        #expect(abs(match.driftPixels) == 3)
    }

    @Test func repeatedHeaderDoesNotDuplicate() throws {
        let page = try #require(ScrollFixtures.textPage(width: Self.width, height: 600))
        let rawPrevious = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let rawNext = try #require(
            ScrollFixtures.frame(of: page, offset: 60, length: Self.frameLength, axis: .vertical))
        let previous = try #require(ScrollFixtures.withHeader(rawPrevious, rows: 40))
        let next = try #require(ScrollFixtures.withHeader(rawNext, rows: 40))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: next, axis: .vertical, limits: ScrollLimits()))
        // The true shift survives the 40 repeated header rows. The
        // (overlap, sticky) decomposition is an implementation
        // detail — plain (140, 0) and sticky (100, 40) stitch the
        // same pixels — so the contract pins the new-content start.
        #expect(match.stickyPixels + match.overlapPixels == 140)
        #expect(match.driftPixels == 0)
        #expect(match.agreement >= 0.90)
    }

    @Test func highContrastHeaderFindsStickyJoint() throws {
        let page = try #require(ScrollFixtures.textPage(width: Self.width, height: 600))
        let rawPrevious = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let rawNext = try #require(
            ScrollFixtures.frame(of: page, offset: 60, length: Self.frameLength, axis: .vertical))
        // A near-black header mismatches the light body so badly
        // that no plain overlap verifies; the sticky search must
        // find the exact joint.
        let previous = try #require(ScrollFixtures.withHeader(rawPrevious, rows: 40, background: 20 / 255))
        let next = try #require(ScrollFixtures.withHeader(rawNext, rows: 40, background: 20 / 255))
        let match = try #require(
            ScrollOverlap.match(previous: previous, next: next, axis: .vertical, limits: ScrollLimits()))
        #expect(match.overlapPixels == 100)
        #expect(match.stickyPixels == 40)
        #expect(match.driftPixels == 0)
    }

    @Test func unrelatedFramesDoNotMatch() throws {
        let first = try #require(ScrollFixtures.texturedPage(width: Self.width, height: Self.frameLength))
        let second = try #require(
            ScrollFixtures.pixelImage(width: Self.width, height: Self.frameLength) { column, row in
                let value = UInt8((column &* 31 &+ row &* 17) & 0xFF)
                return FixturePixel(gray: value)
            })
        #expect(
            ScrollOverlap.match(previous: first, next: second, axis: .vertical, limits: ScrollLimits()) == nil)
    }

    @Test func periodicContentIsAmbiguityNotSignal() throws {
        // A 20-pixel repeating pattern matches at many shifts; with no
        // expected shift the stitcher refuses to guess.
        let page = try #require(
            ScrollFixtures.pixelImage(width: Self.width, height: 600) { _, row in
                let value: UInt8 = (row / 20) % 2 == 0 ? 240 : 20
                return FixturePixel(gray: value)
            })
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 150, length: Self.frameLength, axis: .vertical))
        #expect(
            ScrollOverlap.match(previous: previous, next: next, axis: .vertical, limits: ScrollLimits()) == nil)
    }

    @Test func expectedShiftBreaksPeriodicTies() throws {
        let page = try #require(
            ScrollFixtures.pixelImage(width: Self.width, height: 600) { _, row in
                let value: UInt8 = (row / 20) % 2 == 0 ? 240 : 20
                return FixturePixel(gray: value)
            })
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: Self.frameLength, axis: .vertical))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 140, length: Self.frameLength, axis: .vertical))
        let match = try #require(
            ScrollOverlap.match(
                previous: previous, next: next, axis: .vertical, limits: ScrollLimits(),
                expectedShiftPixels: 140))
        #expect(match.overlapPixels == 60)
    }

    @Test func mismatchedSizesDoNotMatch() throws {
        let first = try #require(ScrollFixtures.texturedPage(width: Self.width, height: Self.frameLength))
        let second = try #require(ScrollFixtures.texturedPage(width: Self.width, height: Self.frameLength - 10))
        #expect(ScrollOverlap.match(previous: first, next: second, axis: .vertical, limits: ScrollLimits()) == nil)
    }

    @Test func subThresholdShiftDoesNotHallucinateSticky() throws {
        // Reproduces the scroll-smoke end-of-page condition: banded rows
        // scrolled by 8px (< minNewContentPixels = 16) must not lose to
        // a weaker sticky match that duplicates trailing rows.
        let page = try #require(
            ScrollFixtures.pixelImage(width: 420, height: 1600) { column, row in
                let band = row / 32
                let red = UInt8((band * 73 + 31) % 211)
                let green = UInt8((band * 97 + 47) % 211)
                let blue = UInt8((band * 131 + 19) % 211)
                let labelBand = (row % 32) >= 10 && (row % 32) <= 20
                let labelX = 20 + (band * 17) % 160
                let inLabel = labelBand && column >= labelX && column < labelX + 56
                let luma = inLabel ? UInt8(250) : UInt8((Int(red) + Int(green) + Int(blue)) / 3)
                return FixturePixel(gray: luma)
            })
        let previous = try #require(
            ScrollFixtures.frame(of: page, offset: 1272, length: 320, axis: .vertical))
        let next = try #require(
            ScrollFixtures.frame(of: page, offset: 1280, length: 320, axis: .vertical))
        #expect(
            ScrollOverlap.match(
                previous: previous, next: next, axis: .vertical, limits: ScrollLimits(),
                expectedShiftPixels: 106) == nil)
    }
}

@Suite struct FrameComparatorTests {
    @Test func identicalFramesMatch() throws {
        let frame = try #require(ScrollFixtures.texturedPage(width: 120, height: 120))
        #expect(FrameComparator.areSameFrame(frame, frame))
    }

    @Test func shiftedContentDiffers() throws {
        let page = try #require(ScrollFixtures.texturedPage(width: 120, height: 400))
        let first = try #require(ScrollFixtures.frame(of: page, offset: 0, length: 120, axis: .vertical))
        let second = try #require(ScrollFixtures.frame(of: page, offset: 100, length: 120, axis: .vertical))
        #expect(!FrameComparator.areSameFrame(first, second))
    }

    @Test func singlePixelChangeIsIgnored() throws {
        // The sampled comparator deliberately ignores cursor-blink
        // scale changes: end-of-content must not be fooled by them.
        let first = try #require(ScrollFixtures.texturedPage(width: 120, height: 120))
        let changed = try #require(
            ScrollFixtures.occlude(first, rect: CGRect(x: 10, y: 10, width: 1, height: 1), value: 0))
        #expect(FrameComparator.areSameFrame(first, changed))
    }

    @Test func largeBlockChangeDiffers() throws {
        let first = try #require(ScrollFixtures.texturedPage(width: 120, height: 120))
        let changed = try #require(
            ScrollFixtures.occlude(first, rect: CGRect(x: 10, y: 10, width: 60, height: 60), value: 0))
        #expect(!FrameComparator.areSameFrame(first, changed))
    }
}
