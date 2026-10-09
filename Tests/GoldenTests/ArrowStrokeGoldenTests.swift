import CoreGraphics
import Foundation
import OCAnnotation
import TestSupport
import Testing

@Suite struct ArrowStrokeGoldenTests {
    @Test func widthsAcrossEveryArrowStyleMatchReference() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 960, height: 1680, red: 1, green: 1, blue: 1))
        var document = AnnotationDocument(baseImage: base)
        for (row, style) in ArrowStyleID.allCases.enumerated() {
            for (column, width) in [4.0, 12.0, 24.0].enumerated() {
                let center = Double(column * 280 + 180)
                let top = Double(row * 420 + 80)
                document.objects.append(
                    .arrow(
                        id: UUID(),
                        object: ArrowObject(
                            start: CodablePoint(x: center, y: top + 280), end: CodablePoint(x: center, y: top),
                            control: style == .curved ? CodablePoint(x: center + 55, y: top + 140) : nil,
                            style: style, head: style == .doubleHeaded ? .both : .end,
                            color: AnnotationColor(red: 0.65, green: 0.22, blue: 0.89), lineWidth: width)))
            }
        }
        let image = try #require(AnnotationRenderer.render(document))
        let name = "annotation-arrow-widths"
        if ProcessInfo.processInfo.environment["OC_RECORD_GOLDENS"] == "1" {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("References")
            try #require(AnnotationRaster.pngData(image)).write(to: root.appendingPathComponent("\(name).png"))
            return
        }
        let referenceURL = try #require(Bundle.module.url(forResource: name, withExtension: "png"))
        let reference = try #require(TestGradient.image(fromPNG: Data(contentsOf: referenceURL)))
        let result = try #require(TestImageComparator.compare(image, reference, tolerance: 2))
        #expect(result.differingPixelFraction <= 0.001, "ANN-02: arrow proportions changed")
    }
}
