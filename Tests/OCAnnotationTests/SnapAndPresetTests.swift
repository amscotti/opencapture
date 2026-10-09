import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCText
import Testing

@Suite struct HighlighterSnapTests {
    private static func line(left: Double, top: Double, width: Double, height: Double) -> TextBound {
        TextBound(
            rect: OCText.CodableRect(x: left, y: top, width: width, height: height), lineHeight: height)
    }

    @Test func snapAdoptsLineHeightAndKeepsStrokeWidth() {
        let bounds = [Self.line(left: 20, top: 30, width: 200, height: 24)]
        let stroke = CGRect(x: 30, y: 20, width: 60, height: 50)
        let snapped = HighlighterSnap.snap(stroke: stroke, bounds: bounds)
        #expect(snapped.snapped)
        #expect(snapped.rect.minY == 30)
        #expect(snapped.rect.height == 24)
        #expect(snapped.rect.minX == 20)
        #expect(snapped.rect.maxX == 220)
    }

    @Test func snapUnionsCoveredLines() {
        let bounds = [
            Self.line(left: 20, top: 30, width: 200, height: 20),
            Self.line(left: 20, top: 60, width: 200, height: 20),
        ]
        let stroke = CGRect(x: 30, y: 25, width: 60, height: 60)
        let snapped = HighlighterSnap.snap(stroke: stroke, bounds: bounds)
        #expect(snapped.snapped)
        #expect(snapped.rect.minY == 30)
        #expect(snapped.rect.maxY == 80)
    }

    @Test func narrowOverlapDoesNotQualify() {
        // Stroke covers 10 of 200 px: below the 20% threshold.
        let bounds = [Self.line(left: 20, top: 30, width: 200, height: 20)]
        let stroke = CGRect(x: 210, y: 20, width: 20, height: 40)
        let snapped = HighlighterSnap.snap(stroke: stroke, bounds: bounds)
        #expect(!snapped.snapped)
    }

    @Test func fallbackUsesManualHeightCenteredOnStroke() {
        let stroke = CGRect(x: 30, y: 20, width: 60, height: 50)
        let snapped = HighlighterSnap.snap(stroke: stroke, bounds: [], manualHeight: 28)
        #expect(!snapped.snapped)
        #expect(snapped.rect == CGRect(x: 30, y: 31, width: 60, height: 28))
    }
}

@Suite struct AnnotationPresetTests {
    @Test func stylePresetRoundTripsThroughEnvelope() throws {
        let preset = AnnotationStylePreset(
            tool: "arrow", color: .blue, lineWidth: 6, arrowStyle: .curved)
        let envelope = try AnnotationStylePresets.envelope(name: "Brand arrow", preset: preset)
        #expect(envelope.kind == "annotation-style.v1")
        #expect(envelope.name == "Brand arrow")
        #expect(AnnotationStylePresets.decode(envelope) == preset)
    }

    @Test func foreignAndCorruptEnvelopesDecodeToNil() {
        let foreign = PresetEnvelope(
            kind: "background.v1", name: "x", payload: Data("{}".utf8))
        #expect(AnnotationStylePresets.decode(foreign) == nil)
        let corrupt = PresetEnvelope(
            kind: "annotation-style.v1", name: "x", payload: Data("nope".utf8))
        #expect(AnnotationStylePresets.decode(corrupt) == nil)
    }
}
