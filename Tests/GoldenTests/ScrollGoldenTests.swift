import CoreGraphics
import Foundation
import OCScroll
import TestSupport
import Testing

/// Scroll stitch goldens: synthetic pages with aperiodic rows slice
/// into overlapping frames; the stitched render must match the
/// reference exactly (seams are pixel joins, not blends). Record
/// mode (`OC_RECORD_GOLDENS=1`) rewrites references from the current
/// stitcher; CI never records.
@Suite struct ScrollGoldenTests {
    @Test func verticalStitchMatchesReference() throws {
        let page = try #require(ScrollGoldenPage.make(width: 96, height: 400, seed: 0xACE))
        var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
        // True overlap is 80px (above the 48px minimum): smaller
        // overlaps are unmatchable by contract, not by failure.
        for offset in [0, 80, 160] {
            let frame = try #require(
                page.cropping(
                    to: CGRect(x: 0, y: offset, width: 96, height: 160)))
            _ = try stitcher.append(frame)
        }
        let rendered = try stitcher.render().image
        // Correctness first: the stitch must equal the page region
        // exactly, so a recorded golden can never bake in a
        // mis-stitch. The PNG then guards against regressions.
        let expected = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: 96, height: 320)))
        let equality = try #require(TestImageComparator.compare(rendered, expected, tolerance: 0))
        #expect(equality.differingPixelFraction == 0)
        try Self.check(rendered, reference: "scroll-vertical-seam")
    }

    @Test func horizontalStitchMatchesReference() throws {
        let page = try #require(ScrollGoldenPage.make(width: 400, height: 96, seed: 0x0DD))
        var stitcher = ScrollStitcher(axis: .horizontal, limits: ScrollLimits())
        for offset in [0, 80, 160] {
            let frame = try #require(
                page.cropping(
                    to: CGRect(x: offset, y: 0, width: 160, height: 96)))
            _ = try stitcher.append(frame)
        }
        let rendered = try stitcher.render().image
        let expected = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: 320, height: 96)))
        let equality = try #require(TestImageComparator.compare(rendered, expected, tolerance: 0))
        #expect(equality.differingPixelFraction == 0)
        try Self.check(rendered, reference: "scroll-horizontal-seam")
    }

    // MARK: - Harness

    private static func check(_ rendered: CGImage, reference name: String) throws {
        if ProcessInfo.processInfo.environment["OC_RECORD_GOLDENS"] == "1" {
            try record(rendered, reference: name)
            return
        }
        let referenceURL = try #require(Bundle.module.url(forResource: name, withExtension: "png"))
        let referenceData = try Data(contentsOf: referenceURL)
        let reference = try #require(TestGradient.image(fromPNG: referenceData))
        let comparison = try #require(TestImageComparator.compare(rendered, reference, tolerance: 0))
        #expect(
            comparison.differingPixelFraction == 0,
            "differing fraction \(comparison.differingPixelFraction), max delta \(comparison.maxChannelDelta)")
    }

    private static func record(_ image: CGImage, reference name: String) throws {
        let data = try #require(TestGradient.pngData(from: image))
        let references = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("References", isDirectory: true)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try data.write(to: references.appendingPathComponent("\(name).png", isDirectory: false))
    }
}

/// Deterministic aperiodic page: seeded row/column bases plus
/// coordinate texture, so every overlap offset aligns uniquely and
/// the stitch path is fully determined.
enum ScrollGoldenPage {
    static func make(width: Int, height: Int, seed: UInt64) -> CGImage? {
        var state = seed
        func next(bound: Int) -> Int {
            state = state &* 6_364_136_223_846_796_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let rowBase = (0..<height).map { _ in 16 + next(bound: 224) }
        let colBase = (0..<width).map { _ in next(bound: 128) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let tex = ((column &* 73 &+ (column &* row) &* 37) & 0xF) - 8
                let value = UInt8(min(max(rowBase[row] / 2 + colBase[column] / 2 + tex, 0), 255))
                let base = (row * width + column) * 4
                pixels[base] = value
                pixels[base + 1] = 255 &- value
                pixels[base + 2] = UInt8((Int(value) &* 3) & 0xFF)
                pixels[base + 3] = 255
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let provider = CGDataProvider(data: Data(pixels) as CFData)
        else {
            return nil
        }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
