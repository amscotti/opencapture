import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCDesign
import OCPlatform
import OCSettings
import TestSupport
import Testing

@testable import OCUIOverlay

@Suite struct OverlayRegressionTests {
    @Test func resizeHandleClampsWithoutSlidingOppositeEdge() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)

        let leftPastRight = ResizeHandle.left.apply(to: rect, draggedTo: CGPoint(x: 350, y: 150))
        #expect(leftPastRight.maxX == rect.maxX)
        #expect(leftPastRight.width == 1)

        let bottomPastTop = ResizeHandle.bottom.apply(to: rect, draggedTo: CGPoint(x: 150, y: 300))
        #expect(bottomPastTop.maxY == rect.maxY)
        #expect(bottomPastTop.height == 1)

        let topLeftPastOpposite = ResizeHandle.topLeft.apply(to: rect, draggedTo: CGPoint(x: 400, y: 50))
        #expect(topLeftPastOpposite.maxX == rect.maxX)
        #expect(topLeftPastOpposite.minY == rect.minY)
        #expect(topLeftPastOpposite.width == 1)
        #expect(topLeftPastOpposite.height == 1)
    }

    @Test @MainActor func keyboardNudgeMovesOnePixelWithoutSnappingBackToEdge() {
        let display = DisplaySnapshot(
            displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 1, isMain: true)
        let model = SelectionModel(displays: [display], windows: [], mainHeightPoints: 800)
        model.setSelection(CGRect(x: 0, y: 100, width: 200, height: 100))
        model.nudge(deltaX: 1, deltaY: 0, large: false)
        #expect(model.selectionAppKit?.minX == 1)
        #expect(model.snappedEdges.isEmpty)
    }

    @Test func toolbarOffsetClampsWithinDisplayBounds() {
        let container = CGSize(width: 1440, height: 900)
        let toolbar = CGSize(width: 400, height: 44)
        let clamped = OverlayToolbarPosition.clamped(
            CGSize(width: 5000, height: -5000), toolbarSize: toolbar, containerSize: container)
        let margin = CGFloat(OCDesignTokens.Geometry.paddingS)
        let expectedWidth: CGFloat = (1440 - 400) / 2 - margin
        let expectedHeight: CGFloat = margin + 44 + CGFloat(OCDesignTokens.Geometry.paddingL * 2) - 900
        #expect(clamped.width == expectedWidth)
        #expect(clamped.height == expectedHeight)
    }

    @Test @MainActor func compactQAOThumbnailBudgetsAllMovieButtons() {
        let compact = QAOCardSize.compact.panelWidth
        let width = QAOCardView.thumbnailWidth(cardWidth: compact, isMovie: true, autoSaved: true)
        let buttons = 7.0 * OCDesignTokens.Geometry.hitTarget + 6.0 * OCDesignTokens.Geometry.paddingXS
        let padding = OCDesignTokens.Geometry.paddingS * 5
        #expect(width + buttons + padding <= compact)
        #expect(width > 1)
    }

    @Test func loupeNearCornerKeepsAspectRatioAndCenterPixelUndistorted() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let sampled = try #require(
            LoupeSampler.sample(
                frozen: card, centerPixels: CGPoint(x: 0.5, y: 0.5), diameter: 40, zoom: 8))
        #expect(sampled.width == 40 && sampled.height == 40)
        // Top-left quadrant of the loupe is out-of-bounds -> black.
        let outOfBounds = try #require(SyntheticCaptureImage.pixel(sampled, pointX: 4, pointY: 4))
        #expect(outOfBounds.red == 0 && outOfBounds.green == 0 && outOfBounds.blue == 0)
        // Center and bottom-right of center map onto the red corner pixel (0, 0).
        let centerPixel = try #require(SyntheticCaptureImage.pixel(sampled, pointX: 22, pointY: 22))
        #expect(centerPixel.red == 255 && centerPixel.green == 0 && centerPixel.blue == 0)
    }

    @Test @MainActor func pinPersistsInitialFrameWithoutDoubleWrite() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinManagerRegression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let files = JournaledFileStore(root: root.appendingPathComponent("temp"))
        let store = PinStore(root: root.appendingPathComponent("pins"), files: files)
        let manager = PinManager(store: store)
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let png = try #require(NSBitmapImageRep(cgImage: card).representation(using: .png, properties: [:]))
        let frame = CGRect(x: 120, y: 240, width: 128, height: 128)
        let record = try await manager.pin(
            pngData: png, name: "Shot.png", pixelWidth: 64, pixelHeight: 64, frame: frame)
        #expect(record.frame == StoredRect(minX: 120, minY: 240, width: 128, height: 128))
        let persisted = try #require(await store.pin(id: record.id))
        #expect(persisted.frame == record.frame)
        await manager.close(id: record.id)
    }
}
