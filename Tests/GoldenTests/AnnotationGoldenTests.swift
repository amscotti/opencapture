import CoreGraphics
import Foundation
import ImageIO
import OCAnnotation
import OCCore
import OCExport
import OCSettings
import TestSupport
import Testing

/// Annotation renderer goldens: every tool's pixels, crop/resize,
/// reorientation, and the opaque-fill redaction primitive. Record mode
/// (`OC_RECORD_GOLDENS=1`) rewrites references from the current
/// renderer; CI never records. Text pins fixed families so OS font
/// drift stays inside tolerance.
@Suite struct AnnotationGoldenTests {
    private static let tolerance: UInt8 = 2
    private static let maxDifferingFraction = 0.001

    @Test func toolsCompositeMatchesReference() throws {
        let base = try #require(TestGradient.render(pixelWidth: 256, pixelHeight: 160))
        let asset = try #require(
            SyntheticCaptureImage.solid(width: 24, height: 24, red: 0.2, green: 0.7, blue: 0.3))
        var document = AnnotationDocument(baseImage: base, imageAssets: ["assets/chip.png": asset])
        document.objects = Self.toolsObjects()
        let rendered = try #require(AnnotationRenderer.render(document))
        try Self.check(rendered, reference: "annotation-tools-composite")
    }

    private static func toolsObjects() -> [AnnotationObject] {
        strokeObjects() + placedObjects()
    }

    private static func strokeObjects() -> [AnnotationObject] {
        [
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 12, y: 20), end: CodablePoint(x: 60, y: 44),
                    style: .straight, head: .end)),
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 12, y: 60), end: CodablePoint(x: 60, y: 84),
                    control: CodablePoint(x: 24, y: 84), style: .curved, head: .both)),
            .line(
                id: UUID(),
                object: LineObject(start: CodablePoint(x: 70, y: 20), end: CodablePoint(x: 110, y: 44))),
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .rectangle, rect: CodableRect(CGRect(x: 70, y: 56, width: 40, height: 28)))),
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .filledRectangle,
                    rect: CodableRect(CGRect(x: 118, y: 56, width: 40, height: 28)),
                    color: .blue)),
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .ellipse, rect: CodableRect(CGRect(x: 166, y: 56, width: 40, height: 28)))),
            .pencil(
                id: UUID(),
                object: PencilObject(points: [
                    CodablePoint(x: 118, y: 20), CodablePoint(x: 130, y: 30),
                    CodablePoint(x: 142, y: 22), CodablePoint(x: 154, y: 34),
                ])),
            .highlighter(
                id: UUID(),
                object: HighlighterObject(
                    rect: CodableRect(CGRect(x: 166, y: 20, width: 72, height: 18)))),
        ]
    }

    private static func placedObjects() -> [AnnotationObject] {
        [
            .text(
                id: UUID(),
                object: TextObject(
                    text: "Caption", frame: CodableRect(CGRect(x: 12, y: 100, width: 100, height: 28)),
                    style: .body, fontSize: 20)),
            .counter(
                id: UUID(), object: CounterObject(number: 3, center: CodablePoint(x: 140, y: 114))),
            .spotlight(
                id: UUID(),
                object: SpotlightObject(rect: CodableRect(CGRect(x: 170, y: 100, width: 68, height: 40)))),
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 12, y: 132, width: 56, height: 20)), effect: .pixelate)),
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 76, y: 132, width: 56, height: 20)), effect: .blur)),
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 140, y: 132, width: 56, height: 20)), effect: .opaqueFill)),
            .image(
                id: UUID(),
                object: ImageObject(
                    assetName: "assets/chip.png",
                    rect: CodableRect(CGRect(x: 208, y: 128, width: 32, height: 24)))),
        ]
    }

    @Test func cropAndResizeMatchesReference() throws {
        let base = try #require(TestGradient.render(pixelWidth: 160, pixelHeight: 120))
        var document = AnnotationDocument(
            baseImage: base,
            canvas: CanvasState(cropRect: CodableRect(CGRect(x: 20, y: 20, width: 120, height: 80))))
        document.objects = [
            .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 30, y: 30), end: CodablePoint(x: 120, y: 80)))
        ]
        guard
            let resize = DocumentEdits.resize(document, to: CGSize(width: 60, height: 40)),
            let rendered = Self.renderedApplying(resize, to: document)
        else {
            Issue.record("resize command failed")
            return
        }
        try Self.check(rendered, reference: "annotation-crop-resize")
    }

    @Test func reorientMatchesReference() throws {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 48))
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .text(
                id: UUID(),
                object: TextObject(
                    text: "R", frame: CodableRect(CGRect(x: 8, y: 8, width: 24, height: 24)),
                    style: .body, fontSize: 20))
        ]
        guard
            let command = DocumentEdits.reorient(document, .rotate90CW),
            let rendered = Self.renderedApplying(command, to: document)
        else {
            Issue.record("reorient command failed")
            return
        }
        // 90 CW moves BL(blue)->TL, TL(red)->TR, BR(white)->BL, TR(green)->BR.
        let topLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 10, pointY: 10))
        let topRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 42, pointY: 6))
        let bottomLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 10, pointY: 54))
        let bottomRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 38, pointY: 54))
        #expect(topLeft.blue > 220 && topLeft.red < 30 && topLeft.green < 30)
        #expect(topRight.red > 220 && topRight.green < 30 && topRight.blue < 30)
        #expect(bottomLeft.red > 220 && bottomLeft.green > 220 && bottomLeft.blue > 220)
        #expect(bottomRight.green > 220 && bottomRight.red < 30 && bottomRight.blue < 30)
        try Self.check(rendered, reference: "annotation-reorient-cw")
    }

    @Test func opaqueFillArtifactMatchesReference() throws {
        // Opaque fill over a gradient: the artifact golden pins the
        // solid region; the channel test below pins byte behavior.
        let base = try #require(TestGradient.render(pixelWidth: 120, pixelHeight: 80))
        var document = AnnotationDocument(baseImage: base)
        let mask = CGRect(x: 30, y: 20, width: 60, height: 40)
        document.objects = [
            .obscure(id: UUID(), object: ObscureObject(rect: CodableRect(mask), effect: .opaqueFill))
        ]
        let rendered = try #require(AnnotationRenderer.render(document))
        // The masked region is uniformly solid: every sampled pixel is
        // full black (default fill) with zero gradient bleed.
        for pointX in stride(from: Int(mask.minX) + 2, to: Int(mask.maxX) - 2, by: 7) {
            for pointY in stride(from: Int(mask.minY) + 2, to: Int(mask.maxY) - 2, by: 7) {
                let pixel = try #require(
                    SyntheticCaptureImage.pixel(rendered, pointX: pointX, pointY: pointY))
                #expect(pixel.red == 0 && pixel.green == 0 && pixel.blue == 0)
            }
        }
        try Self.check(rendered, reference: "annotation-opaque-fill")
    }

    @Test func opaqueFillIsIdenticalOnEveryOutputChannel() async throws {
        // File, clipboard, and drag-out encode the same flattened
        // render through PNG; decoded pixels must agree exactly.
        let base = try #require(TestGradient.render(pixelWidth: 120, pixelHeight: 80))
        var document = AnnotationDocument(baseImage: base)
        document.objects = [
            .obscure(
                id: UUID(),
                object: ObscureObject(
                    rect: CodableRect(CGRect(x: 30, y: 20, width: 60, height: 40)), effect: .opaqueFill))
        ]
        let flattened = try #require(AnnotationRenderer.render(document))
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("opencapture-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = ExportPipeline(files: JournaledFileStore(root: root))
        let prepared = try await pipeline.prepareFile(
            image: flattened, filename: "redacted.png", format: .png, quality: 1)
        let clipboard = try pipeline.prepareClipboardBytes(image: flattened)
        let drag = try #require(AnnotationRaster.pngData(flattened))
        let fileImage = try #require(TestGradient.image(fromPNG: prepared.encoded.data))
        let clipboardImage = try #require(TestGradient.image(fromPNG: clipboard.data))
        let dragImage = try #require(TestGradient.image(fromPNG: drag))
        for (name, image) in [("clipboard", clipboardImage), ("drag", dragImage)] {
            let comparison = try #require(TestImageComparator.compare(image, fileImage, tolerance: 0))
            #expect(
                comparison.differingPixelFraction == 0,
                "\(name) channel differs: \(comparison.differingPixelFraction)")
        }
        await pipeline.discard(prepared)
    }

    // MARK: - Harness

    private static func renderedApplying(
        _ command: any AnnotationCommand, to document: AnnotationDocument
    ) -> CGImage? {
        var mutable = document
        do {
            try command.apply(to: &mutable)
        } catch {
            return nil
        }
        return AnnotationRenderer.render(mutable)
    }

    private static func check(_ rendered: CGImage, reference name: String) throws {
        if ProcessInfo.processInfo.environment["OC_RECORD_GOLDENS"] == "1" {
            try record(rendered, reference: name)
            return
        }
        let referenceURL = try #require(Bundle.module.url(forResource: name, withExtension: "png"))
        let referenceData = try Data(contentsOf: referenceURL)
        let reference = try #require(TestGradient.image(fromPNG: referenceData))
        let comparison = try #require(TestImageComparator.compare(rendered, reference, tolerance: tolerance))
        #expect(
            comparison.differingPixelFraction <= maxDifferingFraction,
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
