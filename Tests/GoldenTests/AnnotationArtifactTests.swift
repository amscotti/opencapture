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
        // DoD 3 inspection: flattened redacted renders encode to raw
        // pixels only — no EXIF capture tags, GPS, IPTC, auxiliary
        // data, or secondary images survive on any format.
        let base = try #require(TestGradient.render(pixelWidth: 64, pixelHeight: 48))
        var document = AnnotationDocument(baseImage: base)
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
