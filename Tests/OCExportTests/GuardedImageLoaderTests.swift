import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCExport
import TestSupport
import Testing
import UniformTypeIdentifiers

@Suite struct GuardedImageLoaderTests {
    @Test func loadNormalizedPNGStripsMetadataAndRoundTripsPixels() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("tagged.jpg")
        let image = try #require(SyntheticCaptureImage.solid(width: 24, height: 16, red: 0.2, green: 0.6, blue: 0.9))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let exif: [CFString: Any] = [kCGImagePropertyExifUserComment: "secret-gps-comment"]
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 37.7749, kCGImagePropertyGPSLongitude: -122.4194]
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyGPSDictionary: gps,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let asset = try GuardedImageLoader.loadNormalizedPNG(from: url)
        #expect(asset.image.width == 24)
        #expect(asset.image.height == 16)
        let source = try #require(CGImageSourceCreateWithData(asset.pngData as CFData, nil))
        let outProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let outExif = outProps?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(outExif?[kCGImagePropertyExifUserComment] == nil)
        #expect(outProps?[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test func rejectsOversizedEncodedFileAndOversizedDimensions() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("small.png")
        let image = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 1, green: 0, blue: 0))
        let png = try GuardedImageLoader.normalizeToPNG(image)
        try png.write(to: url)

        do {
            _ = try GuardedImageLoader.loadImage(from: url, maxEncodedBytes: 8)
            Issue.record("expected byte cap failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "image-too-large")
        }

        do {
            _ = try GuardedImageLoader.loadImage(from: url, maxDimension: 16)
            Issue.record("expected dimension cap failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "image-dimensions-too-large")
        }

        do {
            _ = try GuardedImageLoader.loadImage(from: url, maxPixelCount: 512)
            Issue.record("expected pixel cap failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "image-dimensions-too-large")
        }
    }
}
