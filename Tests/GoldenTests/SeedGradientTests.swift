import CoreGraphics
import Foundation
import TestSupport
import Testing

/// Seed golden: a known gradient renders identically across runs.
/// Record mode (`OC_RECORD_GOLDENS=1 swift test --filter GoldenTests`)
/// rewrites the reference from the current renderer; CI never records.
@Suite struct SeedGradientTests {
    private static let width = 256
    private static let height = 256
    private static let tolerance: UInt8 = 2
    private static let maxDifferingFraction = 0.001

    @Test func gradientRendersDeterministically() throws {
        let actual = try #require(TestGradient.render(pixelWidth: Self.width, pixelHeight: Self.height))
        let expected = try #require(TestGradient.render(pixelWidth: Self.width, pixelHeight: Self.height))
        let comparison = TestImageComparator.compare(actual, expected, tolerance: 0)
        #expect(comparison?.differingPixelFraction == 0)
        #expect(comparison?.maxChannelDelta == 0)
    }

    @Test func sizeMismatchIsAHardFailure() throws {
        let small = try #require(TestGradient.render(pixelWidth: 16, pixelHeight: 16))
        let large = try #require(TestGradient.render(pixelWidth: 32, pixelHeight: 32))
        #expect(TestImageComparator.compare(small, large, tolerance: 255) == nil)
    }

    @Test func seedGradientMatchesReference() throws {
        let rendered = try #require(TestGradient.render(pixelWidth: Self.width, pixelHeight: Self.height))
        if ProcessInfo.processInfo.environment["OC_RECORD_GOLDENS"] == "1" {
            try Self.record(rendered)
            return
        }
        let referenceURL = try #require(Bundle.module.url(forResource: "seed-gradient", withExtension: "png"))
        let referenceData = try Data(contentsOf: referenceURL)
        let reference = try #require(TestGradient.image(fromPNG: referenceData))
        let comparison = try #require(TestImageComparator.compare(rendered, reference, tolerance: Self.tolerance))
        #expect(
            comparison.differingPixelFraction <= Self.maxDifferingFraction,
            "differing fraction \(comparison.differingPixelFraction), max delta \(comparison.maxChannelDelta)"
        )
    }

    private static func record(_ image: CGImage) throws {
        let data = try #require(TestGradient.pngData(from: image))
        let thisFile = URL(fileURLWithPath: #filePath)
        let references =
            thisFile
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/GoldenTests/References", isDirectory: true)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try data.write(to: references.appendingPathComponent("seed-gradient.png", isDirectory: false))
    }
}
