import CoreGraphics
import OCAnnotation
import OCBackground
import Testing

@Suite struct BackgroundTransformTests {
    private func document() throws -> AnnotationDocument {
        var document = try AnnotationFixtures.document()
        document.background = .styled(
            BackgroundStyle(
                padding: 48, alignment: .topLeft, aspect: .ratio(width: 16, height: 9),
                contentOffsetX: 12, contentOffsetY: -6))
        return document
    }

    @Test func resizeScalesOpticalPlacementAndUndoRestoresIt() throws {
        var document = try document()
        let original = document.background
        let target = CGSize(width: document.baseSize.width / 2, height: document.baseSize.height / 2)
        let command = try #require(DocumentEdits.resize(document, to: target))
        try command.apply(to: &document)
        #expect(document.background.style?.contentOffsetX == 6)
        #expect(document.background.style?.contentOffsetY == -3)
        try command.revert(to: &document)
        #expect(document.background == original, "ANN-11/16: background geometry follows the document transaction")
    }

    @Test func clockwiseThenCounterclockwiseRestoresBackgroundPlacement() throws {
        var document = try document()
        let original = document.background
        let clockwise = try #require(DocumentEdits.reorient(document, .rotate90CW))
        try clockwise.apply(to: &document)
        #expect(document.background.style?.contentOffsetX == 6)
        #expect(document.background.style?.contentOffsetY == 12)
        let counterclockwise = try #require(DocumentEdits.reorient(document, .rotate90CCW))
        try counterclockwise.apply(to: &document)
        #expect(document.background == original, "ANN-12: counterclockwise must invert alignment and optical offset")
    }

    @Test func flipsMirrorTheOpticalOffset() throws {
        var horizontal = try document()
        try #require(DocumentEdits.reorient(horizontal, .flipHorizontal)).apply(to: &horizontal)
        #expect(horizontal.background.style?.contentOffsetX == -12)
        #expect(horizontal.background.style?.contentOffsetY == -6)
        var vertical = try document()
        try #require(DocumentEdits.reorient(vertical, .flipVertical)).apply(to: &vertical)
        #expect(vertical.background.style?.contentOffsetX == 12)
        #expect(vertical.background.style?.contentOffsetY == 6)
    }
}
