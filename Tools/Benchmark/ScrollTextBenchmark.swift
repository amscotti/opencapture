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
        return [match, stitch]
    }

    private static func measureText() async -> [CaptureBenchmark.ScenarioResult] {
        let line = CaptureBenchmark.require(
            renderTextLine("Benchmark line 0123456789 OpenCapture"), what: "text-line")
        let recognizer = VisionTextRecognizer()
        _ = try? await recognizer.recognize(line)
        var samples: [Double] = []
        for _ in 0..<5 {
            let start = CFAbsoluteTimeGetCurrent()
            _ = try? await recognizer.recognize(line)
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        samples.sort()
        let stats = CaptureBenchmark.Stats(
            runs: 5, warmup: 1,
            minMs: samples.first ?? 0,
            p50Ms: CaptureBenchmark.percentile(samples, 0.50),
            p95Ms: CaptureBenchmark.percentile(samples, 0.95),
            meanMs: samples.reduce(0, +) / Double(max(samples.count, 1)))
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
