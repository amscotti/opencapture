import AppKit
import CoreGraphics
import CoreText
import Foundation
import OCScroll
import OCText

/// Scroll-stitch and OCR benchmarks: overlap matching, full
/// append-plus-render, and accurate-level text recognition on a
/// rendered line. Regression rows, not §5.10 gates: the scroll
/// loop and overlay keys need a GUI session and stay
/// reviewer-measured.
enum ScrollTextBenchmarkMeasure {
    static func measureScrollAndText() async -> [CaptureBenchmark.ScenarioResult] {
        measureScroll() + (await measureText())
    }

    private static func measureScroll() -> [CaptureBenchmark.ScenarioResult] {
        let page = CaptureBenchmark.require(
            renderScrollPage(width: 800, height: 1200), what: "scroll-page")
        let first = CaptureBenchmark.require(
            page.cropping(to: CGRect(x: 0, y: 0, width: 800, height: 600)), what: "scroll-first")
        let second = CaptureBenchmark.require(
            page.cropping(to: CGRect(x: 0, y: 400, width: 800, height: 600)), what: "scroll-second")
        let match = CaptureBenchmark.bench(
            name: "scroll-match", fixture: "800x600 frames, 200px overlap", runs: 10, warmup: 1
        ) {
            _ = ScrollOverlap.match(
                previous: first, next: second, axis: .vertical, limits: ScrollLimits())
        }
        let stitch = CaptureBenchmark.bench(
            name: "scroll-stitch", fixture: "2-frame append + render", runs: 5, warmup: 1
        ) {
            var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
            _ = try? stitcher.append(first)
            _ = try? stitcher.append(second)
            _ = try? stitcher.render()
        }
        let compare = CaptureBenchmark.bench(
            name: "scroll-frame-compare", fixture: "800x600 FrameComparator.areSameFrame", runs: 20, warmup: 2
        ) {
            _ = FrameComparator.areSameFrame(first, second)
        }
        let bandedPage = CaptureBenchmark.require(
            renderBandedPage(width: 420, height: 1600), what: "banded-scroll-page")
        let tailA = CaptureBenchmark.require(
            bandedPage.cropping(to: CGRect(x: 0, y: 1272, width: 420, height: 320)), what: "tail-a")
        let tailB = CaptureBenchmark.require(
            bandedPage.cropping(to: CGRect(x: 0, y: 1280, width: 420, height: 320)), what: "tail-b")
        let subThreshold = CaptureBenchmark.bench(
            name: "scroll-match-subthreshold", fixture: "420x320 banded, 8px tail shift", runs: 10, warmup: 1
        ) {
            _ = ScrollOverlap.match(
                previous: tailA, next: tailB, axis: .vertical, limits: ScrollLimits(),
                expectedShiftPixels: 106)
        }
        let multiPage = CaptureBenchmark.require(
            renderScrollPage(width: 800, height: 2200), what: "multi-scroll-page")
        let multiFrames = (0..<5).map { idx in
            CaptureBenchmark.require(
                multiPage.cropping(to: CGRect(x: 0, y: idx * 400, width: 800, height: 600)),
                what: "multi-frame-\(idx)")
        }
        let multiStitch = CaptureBenchmark.bench(
            name: "scroll-stitch-multi", fixture: "5x 800x600 vertical append + render", runs: 5, warmup: 1
        ) {
            var stitcher = ScrollStitcher(axis: .vertical, limits: ScrollLimits())
            for frame in multiFrames {
                _ = try? stitcher.append(frame, expectedShiftPixels: 400)
            }
            _ = try? stitcher.render()
        }
        return [match, stitch, compare, subThreshold, multiStitch]
    }

    private static func renderBandedPage(width: Int, height: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let band = row / 32
            let red = UInt8((band * 73 + 31) % 211)
            let green = UInt8((band * 97 + 47) % 211)
            let blue = UInt8((band * 131 + 19) % 211)
            let labelBand = (row % 32) >= 10 && (row % 32) <= 20
            let labelX = 20 + (band * 17) % 160
            for column in 0..<width {
                let inLabel = labelBand && column >= labelX && column < labelX + 56
                let base = (row * width + column) * 4
                pixels[base] = inLabel ? 250 : red
                pixels[base + 1] = inLabel ? 250 : green
                pixels[base + 2] = inLabel ? 250 : blue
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

    private static func measureText() async -> [CaptureBenchmark.ScenarioResult] {
        let line = CaptureBenchmark.require(
            renderTextLine("Benchmark line 0123456789 OpenCapture"), what: "text-line")
        let recognizer = VisionTextRecognizer()
        _ = try? await recognizer.recognize(line)
        let rssBefore = CaptureBenchmark.currentRSSBytes()
        var samples: [Double] = []
        for _ in 0..<5 {
            let start = CFAbsoluteTimeGetCurrent()
            _ = try? await recognizer.recognize(line)
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        let rssAfter = CaptureBenchmark.currentRSSBytes()
        samples.sort()
        let stats = CaptureBenchmark.Stats(
            runs: 5, warmup: 1,
            minMs: samples.first ?? 0,
            p50Ms: CaptureBenchmark.percentile(samples, 0.50),
            p95Ms: CaptureBenchmark.percentile(samples, 0.95),
            maxMs: samples.last ?? 0,
            meanMs: samples.reduce(0, +) / Double(max(samples.count, 1)),
            rssDeltaBytes: rssAfter - rssBefore)
        return [
            CaptureBenchmark.ScenarioResult(
                name: "ocr-recognize", fixture: "one text line, accurate",
                stats: stats, status: "measured")
        ]
    }

    /// Deterministic aperiodic scroll page: seeded row/column bases
    /// plus coordinate texture, so overlap offsets align uniquely.
    static func renderScrollPage(width: Int, height: Int) -> CGImage? {
        var state: UInt64 = 0xBEAC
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

    static func renderTextLine(_ string: String) -> CGImage? {
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: CGColor(gray: 0.1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let size = CGSize(width: ceil(width + 48), height: ceil(ascent + descent + leading + 48))
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.textPosition = CGPoint(x: 24, y: size.height - 24 - ascent)
        CTLineDraw(line, context)
        return context.makeImage()
    }
}
