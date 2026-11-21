import AppKit
import CoreGraphics
import CoreText
import Foundation
import OCCore
import OCText
import Testing
import Vision

/// Renders corpus strings the way UI text looks on screen: dark
/// text on a light background. Latin scripts use Helvetica;
/// Japanese uses Hiragino Sans, which ships with macOS.
enum CorpusRenderer {
    static func render(
        _ string: String, fontName: String = "Helvetica", fontSize: CGFloat = 48
    ) -> CGImage? {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: CGColor(gray: 0.1, alpha: 1),
        ]
        let attributed = NSAttributedString(string: string, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let padding: CGFloat = 24
        let size = CGSize(
            width: ceil(width + padding * 2),
            height: ceil(ascent + descent + leading + padding * 2))
        guard size.width > 1, size.height > 1 else {
            return nil
        }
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
        // Unflipped Quartz space: glyphs rise from the baseline, so the
        // baseline sits one ascent below the top padding. Flipping the
        // CTM here would mirror the glyphs upside down.
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: padding, y: size.height - padding - ascent)
        CTLineDraw(line, context)
        return context.makeImage()
    }
}

/// Fixed corpus of UI-like strings in three languages, one with a
/// non-Latin script. Each entry pins a recognition contract: exact
/// rendering in, exact text out. Grouped by language so the error
/// budget applies per language, not pooled.
enum Corpus {
    struct LanguageSet {
        var tag: String
        var fontName: String
        var strings: [String]
    }

    static let sets: [LanguageSet] = [
        LanguageSet(
            tag: "en", fontName: "Helvetica",
            strings: [
                "OpenCapture Settings",
                "Take a scrolling capture",
                "Meeting notes 2026-10-06",
                "Total: $1,234.56",
                "https://example.com/docs",
                "Error 404: page not found",
                "ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                "abcdefghijklmnopqrstuvwxyz",
                "0123456789",
                "Width 1920 x Height 1080",
            ]),
        LanguageSet(
            tag: "de", fontName: "Helvetica",
            strings: [
                "Größe ändern",
                "Menüeinstellungen öffnen",
                "Straße und Plätze",
                "Zürich 12,50 €",
            ]),
        LanguageSet(
            tag: "ja", fontName: "HiraginoSans-W3",
            strings: [
                "設定を開く",
                "キャプチャを開始",
                "こんにちは世界",
                "東京都渋谷区",
            ]),
    ]
}

/// Machine-readable corpus record: per-item hypothesis, error
/// rate, and latency beside the fixtures that produced it.
/// Written only in record mode (`OC_RECORD_CORPUS=1`); normal
/// runs assert budgets without touching the tree.
enum CorpusRecord {
    struct Item: Codable, Sendable {
        var language: String
        var reference: String
        var hypothesis: String
        var errorRate: Double
        var durationMs: Double
    }

    struct File: Codable {
        var generated: String
        var recognitionLevel: String
        /// How hypotheses are normalized before scoring.
        var normalization: String
        /// Pinned Vision text-request revision (acceptance baseline).
        var revision: Int
        /// OS the record was produced on (minimum/current dependence).
        var osVersion: String
        var items: [Item]
    }

    /// Scoring contract the record pins: CER over exact code
    /// points, hypothesis joins recognized blocks with single
    /// spaces (no case or whitespace folding).
    static let normalization = "exact-code-points; blocks joined with single spaces"

    static func write(_ items: [Item]) throws {
        let url = URL(fileURLWithPath: "Tests/OCTextTests/Corpus/record.json")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = File(
            generated: ISO8601DateFormatter().string(from: Date()),
            recognitionLevel: "accurate",
            normalization: normalization,
            revision: VisionTextRecognizer.requestRevision,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            items: items)
        let data = try JSONEncoder().encode(file)
        try data.write(to: url)
    }
}

@Suite struct TextAccuracyTests {
    @Test func errorRateIsZeroForIdenticalStrings() {
        #expect(TextAccuracy.characterErrorRate(reference: "hello", hypothesis: "hello") == 0)
        #expect(TextAccuracy.characterErrorRate(reference: "", hypothesis: "") == 0)
    }

    @Test func errorRateCountsEditsOverReferenceLength() {
        // One substitution in five characters.
        #expect(TextAccuracy.characterErrorRate(reference: "hello", hypothesis: "hallo") == 0.2)
        // Empty hypothesis misses everything.
        #expect(TextAccuracy.characterErrorRate(reference: "abc", hypothesis: "") == 1)
        // Empty reference with output is a total miss.
        #expect(TextAccuracy.characterErrorRate(reference: "", hypothesis: "x") == 1)
    }

    @Test func wordAccuracyScoresInOrderMatches() {
        #expect(TextAccuracy.wordAccuracy(reference: "a b c", hypothesis: "a b c") == 1)
        #expect(TextAccuracy.wordAccuracy(reference: "a b c", hypothesis: "a x c") == 2.0 / 3.0)
    }
}

@Suite struct VisionTextRecognizerTests {
    @Test func readsRenderedCorpusWithinBudgetPerLanguage() async throws {
        // Automatic language detection (the capture default): no
        // requested languages, three scripts in, three scripts out.
        let recognizer = VisionTextRecognizer()
        var total = 0
        var records: [CorpusRecord.Item] = []
        for set in Corpus.sets {
            let results = try await TextAccuracy.runCorpus(
                set.strings,
                render: { CorpusRenderer.render($0, fontName: set.fontName) },
                recognize: { try await recognizer.recognize($0) })
            #expect(results.count == set.strings.count)
            total += results.count
            records += results.map {
                CorpusRecord.Item(
                    language: set.tag, reference: $0.reference, hypothesis: $0.hypothesis,
                    errorRate: $0.errorRate, durationMs: $0.duration * 1000)
            }
            let worst = results.map(\.errorRate).max() ?? 1
            #expect(
                worst <= 0.10,
                "language \(set.tag): worst CER \(worst): \(results.map(\.hypothesis))")
            for result in results {
                // Latency is recorded, not gated: recognition must
                // finish, not win a race. The sanity bound catches
                // hangs, not slow machines.
                #expect(result.duration < 60, "language \(set.tag): stuck item")
            }
        }
        #expect(total >= 10)
        if ProcessInfo.processInfo.environment["OC_RECORD_CORPUS"] == "1" {
            try CorpusRecord.write(records)
        }
    }

    @Test func unknownLanguagesAreReported() async throws {
        let image = try #require(CorpusRenderer.render("hello"))
        let recognizer = VisionTextRecognizer(languages: ["xx-Invalid"])
        do {
            _ = try await recognizer.recognize(image)
            Issue.record("bogus language recognized without throwing")
        } catch let error as OCError {
            #expect(error.code == .textLanguageUnsupported)
        }
    }

    @Test func supportedLanguagesCoverTheCorpus() throws {
        // Accurate level (the capture path): fast supports Latin
        // only, which the highlighter's own probe documents. The
        // probe uses the pinned revision, like the recognizer.
        let probe = VNRecognizeTextRequest()
        probe.revision = VisionTextRecognizer.requestRevision
        probe.recognitionLevel = .accurate
        let supported = try probe.supportedRecognitionLanguages()
        for prefix in ["en", "de", "ja"] {
            #expect(
                supported.contains { $0.hasPrefix(prefix) },
                "missing \(prefix) in \(supported)")
        }
    }

    @Test func emptyImageRecognizesNothing() async throws {
        let recognizer = VisionTextRecognizer()
        let blank = try #require(CorpusRenderer.render(" "))
        let recognized = try await recognizer.recognize(blank)
        #expect(recognized.isEmpty)
    }

    @Test func boundsUseTopLeftOrigin() async throws {
        // Two stacked lines: the first line's block must sit above
        // the second in top-left space.
        let top = try #require(CorpusRenderer.render("upper line"))
        let bottom = try #require(CorpusRenderer.render("lower line"))
        guard let stacked = stack(top, bottom) else {
            Issue.record("fixture stacking failed")
            return
        }
        let recognized = try await VisionTextRecognizer().recognize(stacked)
        let texts = recognized.blocks.map(\.text)
        #expect(texts.count == 2)
        guard recognized.blocks.count == 2 else {
            return
        }
        #expect(recognized.blocks[0].bounds.minY < recognized.blocks[1].bounds.minY)
        #expect(recognized.fullText(keepLineBreaks: true).contains("\n"))
        #expect(!recognized.fullText(keepLineBreaks: false).contains("\n"))
    }

    @Test func readingOrderSeparatesCloseRowsOnTallCanvasesByLineHeight() {
        // Simulates a 16,000px tall scrolling capture where two rows are
        // 0.002 normalized units apart (32px), well under the old 0.01 threshold.
        let blocks = [
            RecognizedTextBlock(
                bounds: CGRect(x: 0.5, y: 0.102, width: 0.2, height: 0.0015), text: "row2-right", confidence: 1),
            RecognizedTextBlock(
                bounds: CGRect(x: 0.1, y: 0.100, width: 0.2, height: 0.0015), text: "row1-left", confidence: 1),
            RecognizedTextBlock(
                bounds: CGRect(x: 0.1, y: 0.102, width: 0.2, height: 0.0015), text: "row2-left", confidence: 1),
            RecognizedTextBlock(
                bounds: CGRect(x: 0.5, y: 0.1002, width: 0.2, height: 0.0015), text: "row1-right", confidence: 1),
        ]
        let ordered = VisionTextRecognizer.readingOrder(blocks)
        #expect(ordered.map(\.text) == ["row1-left", "row1-right", "row2-left", "row2-right"])
    }

    private func stack(_ top: CGImage, _ bottom: CGImage) -> CGImage? {
        let width = max(top.width, bottom.width)
        let height = top.height + bottom.height
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.draw(
            top,
            in: CGRect(
                x: 0, y: CGFloat(height - top.height),
                width: CGFloat(top.width), height: CGFloat(top.height)))
        context.draw(
            bottom,
            in: CGRect(
                x: 0, y: 0,
                width: CGFloat(bottom.width), height: CGFloat(bottom.height)))
        return context.makeImage()
    }
}

@Suite struct LinkDetectorTests {
    @Test func findsURLs() {
        let links = LinkDetector.detect(in: "See https://example.com/docs for details")
        #expect(links.count == 1)
        #expect(links.first?.url.absoluteString == "https://example.com/docs")
    }

    @Test func plainTextHasNoLinks() {
        #expect(LinkDetector.detect(in: "Meeting notes 2026-10-06").isEmpty)
        #expect(LinkDetector.detect(in: "").isEmpty)
    }
}
