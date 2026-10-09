import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCSettings
import TestSupport
import Testing

@testable import OCUIEditor

@Suite @MainActor struct EditorSelectionStylingTests {
    @Test func selectModeInspectsAndRestylesAPlacedArrow() throws {
        let model = try EditorModelTests.model()
        model.addArrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 80, y: 40))
        let id = try #require(model.document.objects.first?.id)
        model.tool = .select
        model.select(id: id, additive: false)
        #expect(model.inspectedTool == .arrow)
        let inspector = EditorInspectorBindings(model: model)
        inspector.arrowStyle.wrappedValue = .curved
        inspector.arrowHead.wrappedValue = .start
        inspector.strokeWidth.wrappedValue = 10
        guard case .arrow(_, let payload) = model.document.object(id: id) else {
            Issue.record("Expected the editable arrow")
            return
        }
        #expect(payload.style == .curved && payload.head == .start && payload.lineWidth == 10)
        model.undo()
        #expect(inspector.strokeWidth.wrappedValue == 4)
        model.undo()
        #expect(inspector.arrowHead.wrappedValue == .end)
        model.undo()
        #expect(inspector.arrowStyle.wrappedValue == .straight)
    }

    @Test func multiObjectInspectorGestureIsOneUndoableStyleEdit() throws {
        let model = try EditorModelTests.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        model.addShape(kind: .ellipse, rect: CGRect(x: 50, y: 10, width: 20, height: 20))
        let before = model.document.objects
        model.selection = Set(before.map(\.id))
        model.gestureActive = true
        model.applyStyleChange(.strokeWidth(6))
        model.applyStyleChange(.strokeWidth(10))
        model.gestureActive = false
        #expect(model.document.objects != before)
        model.undo()
        #expect(model.document.objects == before, "ANN-16: the whole inspector gesture reverts together")
    }

    @Test func textStylesAndNumberKeysEditTheSelectedTextInsteadOfUnrelatedDefaults() throws {
        let model = try EditorModelTests.model()
        model.addText(at: CGPoint(x: 10, y: 10), text: "Paragraph\nSecond line")
        let id = try #require(model.editingTextID)
        model.commitText(id: id, text: model.editingText)
        model.selection = [id]
        model.tool = .select
        let inspector = EditorInspectorBindings(model: model)
        inspector.textStyle.wrappedValue = .title
        #expect(inspector.fontSize.wrappedValue == AnnotationDefaults.textSpec(.title).fontSize)
        #expect(model.applySizeShortcut("2"))
        #expect(inspector.fontSize.wrappedValue == 18)
        #expect(model.lineWidth == 4)
        guard case .text(_, let payload) = model.document.object(id: id) else {
            Issue.record("Expected selected text")
            return
        }
        #expect(payload.text == "Paragraph\nSecond line" && payload.style == .title)
    }

    @Test func inlineEditingHidesOldGlyphsAndOutputCommitsTheVisibleDraft() throws {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 320, height: 120))
        let document = AnnotationDocument(baseImage: base)
        let model = EditorModel(
            project: LoadedProject(
                document: document, envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
                compatibility: .compatible), documentName: "Fixture", settings: .defaults)
        model.addText(at: CGPoint(x: 10, y: 10), text: "Old")
        let baseline = try #require(AnnotationRenderer.render(document))
        let editing = try #require(model.renderedImage)
        #expect((editing.dataProvider?.data as Data?) == (baseline.dataProvider?.data as Data?))
        model.editingText = "New draft"
        let output = try #require(model.flattenedImage())
        #expect(model.editingTextID == nil)
        #expect((output.dataProvider?.data as Data?) != (baseline.dataProvider?.data as Data?))
        guard case .text(_, let payload) = model.document.objects.first else {
            Issue.record("Expected committed text")
            return
        }
        #expect(payload.text == "New draft", "ANN-20: output must describe the text the user was editing")
        model.undo()
        guard case .text(_, let prior) = model.document.objects.first else { return }
        #expect(prior.text == "Old")
    }

    @Test func inlineFontsMatchTheNamedStyleTraitsUsedByExport() {
        let title = InlineTextEditorView(
            text: .constant("Title"), fontSize: 44, style: .title, textColor: .black, onCommit: {})
        let quote = InlineTextEditorView(
            text: .constant("Quote"), fontSize: 24, style: .quote, textColor: .black, onCommit: {})
        let code = InlineTextEditorView(
            text: .constant("Code"), fontSize: 20, style: .code, textColor: .black, onCommit: {})
        #expect(title.resolvedFont.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(quote.resolvedFont.fontDescriptor.symbolicTraits.contains(.italic))
        #expect(code.resolvedFont.familyName == "Menlo")
    }
}
