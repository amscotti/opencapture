import CoreGraphics
import Foundation
import ImageIO
import OCAnnotation
import OCExport
import OCSettings
import TestSupport
import Testing

/// Redaction artifact inspection (kept out of the main golden suite so
/// the reference-comparison type stays under the body-length limit).
extension AnnotationGoldenTests {
    @Test func encodedArtifactsCarryNoEmbeddedMetadata() throws {
        // Seed explicit EXIF, GPS, and IPTC metadata onto an input image,
        // decode it into an annotation document, and confirm flattened PNG,
        // JPEG, and HEIC exports strip every seeded metadata tag.
        let base = try #require(TestGradient.render(pixelWidth: 64, pixelHeight: 48))
        let seededData = try Self.encodeWithMetadata(base)
        let seededProperties = try #require(Self.imageProperties(of: seededData))
        #expect(seededProperties[kCGImagePropertyGPSDictionary] != nil)
        #expect(seededProperties[kCGImagePropertyIPTCDictionary] != nil)
        let source = try #require(CGImageSourceCreateWithData(seededData as CFData, nil))
        let decodedBase = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))

        var document = AnnotationDocument(baseImage: decodedBase)
        document.objects = [
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 10, y: 10, width: 44, height: 28)), effect: .opaqueFill))
        ]
        let flattened = try #require(AnnotationRenderer.render(document))
        for format in [ExportImageFormat.png, .jpeg, .heic] {
            let encoded = try ImageEncoder.encode(flattened, format: format, quality: 0.9)
            let properties = try #require(Self.imageProperties(of: encoded.data))
            // GPS/IPTC/auxiliary dictionaries must be absent entirely.
            for key in [
                kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary,
                kCGImagePropertyExifAuxDictionary,
            ] {
                #expect(
                    properties[key] == nil,
                    "\(format.rawValue) leaks \(key as String)")
            }
            // ImageIO derives dimensions/colorspace into {Exif} on read;
            // anything beyond that set is embedded capture metadata.
            if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                let allowed: Set<CFString> = [
                    kCGImagePropertyExifColorSpace, kCGImagePropertyExifPixelXDimension,
                    kCGImagePropertyExifPixelYDimension,
                ]
                #expect(
                    Set(exif.keys).isSubset(of: allowed),
                    "\(format.rawValue) embeds EXIF tags \(Set(exif.keys).subtracting(allowed))")
            }
            // One image per container: no secondary/attachment images.
            #expect(
                Self.imageCount(of: encoded.data) == 1,
                "\(format.rawValue) carries extra images")
        }
    }

    @Test func pixelateAndBlurObscureMaskedContent() throws {
        let striped = try Self.stripedImage(width: 64, height: 48, stripeWidth: 2)
        var document = AnnotationDocument(baseImage: striped)
        document.objects = [
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 4, y: 4, width: 24, height: 40)),
                    effect: .pixelate, intensity: 10)),
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 36, y: 4, width: 24, height: 40)),
                    effect: .blur, intensity: 6)),
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        // Blur blends alternating 2px black/white stripes into mid-tones.
        let blurRange = 40..<56
        var blendedCount = 0
        for pointX in blurRange {
            let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: pointX, pointY: 24))
            if pixel.red > 20 && pixel.red < 235 {
                blendedCount += 1
            }
        }
        #expect(blendedCount == blurRange.count, "blur left unblended raw stripe pixels")

        // Pixelate destroys 2px high-frequency alternation into wide uniform blocks.
        let pixelateColors = try (8..<24).map { pointX in
            try #require(SyntheticCaptureImage.pixel(rendered, pointX: pointX, pointY: 24)).red
        }
        let transitions = zip(pixelateColors, pixelateColors.dropFirst()).filter { abs(Int($0) - Int($1)) > 20 }.count
        #expect(transitions <= 3, "pixelate preserved raw 2px stripe alternation (transitions=\(transitions))")

        let unmaskedBlack = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 32, pointY: 24))
        let unmaskedWhite = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 34, pointY: 24))
        #expect(unmaskedBlack.red == 0 && unmaskedWhite.red == 255)
    }

    private static func encodeWithMetadata(_ image: CGImage) throws -> Data {
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:10:07 12:00:00",
                kCGImagePropertyExifUserComment: "sensitive-comment",
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.3349,
                kCGImagePropertyGPSLongitude: 122.0090,
            ],
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCity: "Cupertino"
            ],
        ]
        CGImageDestinationAddImage(dest, image, metadata as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private static func stripedImage(width: Int, height: Int, stripeWidth: Int) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        for col in stride(from: 0, to: width, by: stripeWidth * 2) {
            context.fill(CGRect(x: col, y: 0, width: stripeWidth, height: height))
        }
        return try #require(context.makeImage())
    }

    private static func imageProperties(of data: Data) -> [CFString: Any]? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        else {
            return nil
        }
        return properties as? [CFString: Any]
    }

    private static func imageCount(of data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceGetCount(source)
    }
}
