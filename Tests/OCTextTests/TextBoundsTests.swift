import CoreGraphics
import CoreText
import Foundation
import OCText
import TestSupport
import Testing

/// Fake provider with invocation counting for cache tests.
final class FakeTextBoundsProvider: TextBoundsProvider, Sendable {
    let result: TextBoundsResult?
    private let counter = InvocationCounter()

    init(result: TextBoundsResult?) {
        self.result = result
    }

    func detectBounds(in image: CGImage, sourceRevision: UInt64) async throws -> TextBoundsResult {
        await counter.increment()
        if let result {
            return result
        }
        throw FakeError.failed
    }

    var invocations: Int {
        get async { await counter.value }
    }

    enum FakeError: Error {
        case failed
    }
}

private actor InvocationCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}

@Suite struct CachedTextBoundsTests {
    @Test func cachesPerSourceRevision() async throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 32, height: 32))
        let result = TextBoundsResult(
            bounds: [TextBound(rect: CodableRect(x: 0, y: 0, width: 10, height: 10), lineHeight: 10)],
            sourceRevision: 7, requestRevision: 1)
        let provider = CachedTextBoundsProvider(inner: FakeTextBoundsProvider(result: result))
        #expect(await provider.cachedBounds(for: 7) == nil)
        let first = await provider.bounds(for: base, sourceRevision: 7)
        #expect(first == result)
        let second = await provider.bounds(for: base, sourceRevision: 7)
        #expect(second == result)
        #expect(await provider.cachedRevisionCount == 1)
    }

    @Test func detectionRunsOncePerRevision() async throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 32, height: 32))
        let fake = FakeTextBoundsProvider(result: TextBoundsResult(bounds: [], sourceRevision: 3, requestRevision: 1))
        let provider = CachedTextBoundsProvider(inner: fake)
        _ = await provider.bounds(for: base, sourceRevision: 3)
        _ = await provider.bounds(for: base, sourceRevision: 3)
        _ = await provider.bounds(for: base, sourceRevision: 4)
        #expect(await fake.invocations == 2)
    }

    @Test func failuresReturnNilAndDoNotCache() async throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 32, height: 32))
        let fake = FakeTextBoundsProvider(result: nil)
        let provider = CachedTextBoundsProvider(inner: fake)
        #expect(await provider.bounds(for: base, sourceRevision: 9) == nil)
        #expect(await provider.cachedBounds(for: 9) == nil)
        #expect(await fake.invocations == 1)
    }

    @Test func pruneKeepsOnlyCurrentRevision() async throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 32, height: 32))
        let fake = FakeTextBoundsProvider(result: TextBoundsResult(bounds: [], sourceRevision: 1, requestRevision: 1))
        let provider = CachedTextBoundsProvider(inner: fake)
        _ = await provider.bounds(for: base, sourceRevision: 1)
        _ = await provider.bounds(for: base, sourceRevision: 2)
        #expect(await provider.cachedRevisionCount == 2)
        await provider.prune(keeping: 2)
        #expect(await provider.cachedRevisionCount == 1)
        #expect(await provider.cachedBounds(for: 2) != nil)
        await provider.prune(keeping: nil)
        #expect(await provider.cachedRevisionCount == 0)
    }
}

@Suite struct VisionTextBoundsTests {
    /// Renders one high-contrast text line for the recognition smoke
    /// test. Fixed family/size keep the fixture stable; the test only
    /// asserts the provider path resolves, not exact strings.
    static func textImage() -> CGImage? {
        let width = 320
        let height = 96
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        let text = "Pack my box 123" as CFString
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 44, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: text as String,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        context.textPosition = CGPoint(x: 16, y: 24)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    @Test func visionProviderFindsRenderedTextLine() async throws {
        let image = try #require(Self.textImage())
        let provider = VisionTextBoundsProvider()
        let result = try await provider.detectBounds(in: image, sourceRevision: 42)
        #expect(result.sourceRevision == 42)
        #expect(result.requestRevision > 0)
        #expect(!result.bounds.isEmpty)
        // Bounds sit inside the image in top-left-origin pixels.
        for bound in result.bounds {
            #expect(bound.cgRect.minX >= 0 && bound.cgRect.minY >= 0)
            #expect(bound.cgRect.maxX <= 320 && bound.cgRect.maxY <= 96)
            #expect(bound.lineHeight > 0)
        }
    }

    @Test func visionReportsSupportedLanguages() throws {
        let languages = try VisionCapabilities.supportedRecognitionLanguages()
        #expect(!languages.isEmpty)
    }
}
