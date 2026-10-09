import CoreGraphics
import Foundation
import Testing

@testable import OCCore

/// Synthetic mixed-scale rig: a Retina main display beside a 1x
/// secondary display, in desktop points.
enum MixedScaleRig {
    static let main = OCDisplayFrame(
        displayID: 1,
        framePoints: CGRect(x: 0, y: 0, width: 1512, height: 982),
        scale: OCScale(pixelsPerPoint: 2))
    static let secondary = OCDisplayFrame(
        displayID: 2,
        framePoints: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
        scale: OCScale(pixelsPerPoint: 1))
    static let displays = [main, secondary]
}

@Suite struct SpanningSelectionTests {
    @Test func singleDisplaySelectionUsesItsScale() {
        let rect = CGRect(x: 100, y: 100, width: 400, height: 300)
        let selection = OCGeometry.classifySelection(rect, displays: MixedScaleRig.displays)
        #expect(selection?.displayIDs == [1])
        #expect(selection?.outputScale == .retina)
    }

    @Test func spanningSelectionUsesMaximumScale() {
        let rect = CGRect(x: 1400, y: 100, width: 400, height: 300)
        let selection = OCGeometry.classifySelection(rect, displays: MixedScaleRig.displays)
        #expect(selection?.displayIDs == [1, 2])
        #expect(selection?.outputScale == .retina)
    }

    @Test func secondaryOnlySelectionUsesUnitScale() {
        let rect = CGRect(x: 1600, y: 100, width: 200, height: 200)
        let selection = OCGeometry.classifySelection(rect, displays: MixedScaleRig.displays)
        #expect(selection?.displayIDs == [2])
        #expect(selection?.outputScale == .one)
    }

    @Test func emptyAndOffscreenSelectionsAreRejected() {
        #expect(
            OCGeometry.classifySelection(CGRect(x: 10, y: 10, width: 0, height: 5), displays: MixedScaleRig.displays)
                == nil)
        #expect(
            OCGeometry.classifySelection(
                CGRect(x: 9999, y: 9999, width: 10, height: 10), displays: MixedScaleRig.displays) == nil)
        #expect(OCGeometry.classifySelection(CGRect(x: 10, y: 10, width: 5, height: 5), displays: []) == nil)
    }

    @Test func outputPixelsAreWholeAndCoverTheSelection() {
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 100.25, y: 100.25, width: 400.5, height: 300.5),
            displayIDs: [1],
            outputScale: .retina)
        let pixels = OCGeometry.outputPixels(for: selection)
        #expect(pixels.width == 802)
        #expect(pixels.height == 602)
        #expect(pixels.minX == pixels.minX.rounded(.down))
    }

    @Test func clipToDisplayPixelsStaysInsideBounds() {
        let rect = CGRect(x: 1400, y: 100, width: 400, height: 300)
        let clipped = OCGeometry.clipToDisplayPixels(rect, display: MixedScaleRig.main)
        #expect(clipped == CGRect(x: 2800, y: 200, width: 224, height: 600))
    }

    @Test func mappedTilesAbutWithoutGaps() {
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 1400, y: 100, width: 400, height: 300),
            displayIDs: [1, 2],
            outputScale: .retina)
        let output = OCGeometry.outputPixels(for: selection)
        let left = OCGeometry.mapToOutput(
            CGRect(x: 1400, y: 100, width: 112, height: 300), selection: selection, outputOrigin: output.origin)
        let right = OCGeometry.mapToOutput(
            CGRect(x: 1512, y: 100, width: 288, height: 300), selection: selection, outputOrigin: output.origin)
        #expect(left.maxX == right.minX)
        #expect(left.minX == 0)
        #expect(right.maxX == output.width)
    }
}

@Suite struct AspectPresetTests {
    @Test func ratioConstrainsDraggedRect() {
        let applied = AspectPreset.ratio(width: 16, height: 9).apply(
            to: CGRect(x: 0, y: 0, width: 400, height: 100), outputScale: .one)
        #expect(abs(applied.width / applied.height - 16.0 / 9.0) < 0.0001)
    }

    @Test func exactPixelsConvertsThroughScale() {
        let applied = AspectPreset.exactPixels(width: 800, height: 600).apply(
            to: CGRect(x: 10, y: 20, width: 5, height: 5), outputScale: .retina)
        #expect(applied.origin == CGPoint(x: 10, y: 20))
        #expect(applied.size == CGSize(width: 400, height: 300))
    }

    @Test func standardRatiosMatchV1Set() {
        let labels = AspectPreset.standardRatios.map { $0.label }
        #expect(labels == ["16:9", "4:3", "5:4", "1:1", "9:16"])
    }
}

@Suite struct ColorPolicyTests {
    @Test func classifiesKnownSpaces() {
        #expect(OCColorPolicy.classify(CGColorSpace(name: CGColorSpace.sRGB)) == .sRGB)
        #expect(OCColorPolicy.classify(CGColorSpace(name: CGColorSpace.displayP3)) == .displayP3)
        #expect(OCColorPolicy.classify(nil) == .other)
    }

    @Test func spanningOutputPrefersWidestSource() {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        let p3Space = CGColorSpace(name: CGColorSpace.displayP3)
        #expect(OCColorPolicy.selectSpanningOutput(sources: [sRGB, sRGB]) == .sRGB)
        #expect(OCColorPolicy.selectSpanningOutput(sources: [sRGB, p3Space]) == .displayP3)
        #expect(OCColorPolicy.selectSpanningOutput(sources: [nil]) == .sRGB)
    }
}
