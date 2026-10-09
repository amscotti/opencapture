import CoreGraphics
import Foundation
import OCBackground

/// High-level edit builders: pure functions that turn a document plus
/// user intent into undoable commands. The UI calls these; it never
/// hand-assembles geometry, so every path shares one tested policy.
public enum DocumentEdits {
    // MARK: - Resize

    /// Builds a resize to `targetSize`, scaling the base raster, every
    /// object, redaction mask, and background geometry by the uniform
    /// factor. Returns nil when the target is degenerate or the raster
    /// cannot be resampled.
    public static func resize(_ document: AnnotationDocument, to targetSize: CGSize) -> ResizeDocumentCommand? {
        guard targetSize.width >= 1, targetSize.height >= 1 else {
            return nil
        }
        let baseSize = document.baseSize
        guard baseSize.width >= 1, baseSize.height >= 1 else {
            return nil
        }
        // Uniform factor from width; height follows to keep pixels
        // square (non-uniform document scales are not offered).
        let factor = Double(targetSize.width / baseSize.width)
        guard factor > 0, factor.isFinite else {
            return nil
        }
        let scaledSize = CGSize(width: baseSize.width * CGFloat(factor), height: baseSize.height * CGFloat(factor))
        guard let base = AnnotationRaster.resample(document.baseImage, to: scaledSize) else {
            return nil
        }
        let objects = document.objects.map { ObjectTransforms.scale($0, by: factor) }
        let canvas = CanvasState(
            cropRect: CodableRect(ObjectTransforms.scale(document.canvas.cropRect.cgRect, by: CGFloat(factor))),
            expandFill: document.canvas.expandFill)
        return ResizeDocumentCommand(
            beforeBase: document.baseImage, afterBase: base,
            beforeObjects: document.objects, afterObjects: objects,
            beforeCanvas: document.canvas, afterCanvas: canvas,
            beforeBackground: document.background,
            afterBackground: scaleBackground(document.background, by: factor))
    }

    static func scaleBackground(_ background: BackgroundState, by factor: Double) -> BackgroundState {
        switch background {
        case .none:
            return .none
        case .styled(var style):
            style.padding *= factor
            style.contentCornerRadius *= factor
            style.shadowRadius *= factor
            style.shadowOffsetY *= factor
            style.contentOffsetX = style.contentOffsetX.map { $0 * factor }
            style.contentOffsetY = style.contentOffsetY.map { $0 * factor }
            return .styled(style)
        }
    }

    // MARK: - Reorient

    /// Builds a rotate/flip command: base pixels plus every object's
    /// geometry move together. Background alignment mirrors on flips;
    /// rotation swaps non-square aspects.
    public static func reorient(
        _ document: AnnotationDocument, _ orientation: ObjectTransforms.Orientation
    ) -> ReorientDocumentCommand? {
        let size = document.baseSize
        guard let base = AnnotationRaster.reorient(document.baseImage, orientation) else {
            return nil
        }
        let objects = document.objects.map { ObjectTransforms.reorient($0, orientation, in: size) }
        let crop = reorientRect(document.canvas.cropRect.cgRect, orientation, in: size)
        let canvas = CanvasState(cropRect: CodableRect(crop), expandFill: document.canvas.expandFill)
        return ReorientDocumentCommand(
            orientation: orientation,
            beforeBase: document.baseImage, afterBase: base,
            beforeObjects: document.objects, afterObjects: objects,
            beforeCanvas: document.canvas, afterCanvas: canvas,
            beforeBackground: document.background,
            afterBackground: reorientBackground(document.background, orientation))
    }

    private static func reorientRect(
        _ rect: CGRect, _ orientation: ObjectTransforms.Orientation, in size: CGSize
    ) -> CGRect {
        switch orientation {
        case .rotate90CW: return ObjectTransforms.rotate90CW(rect, in: size)
        case .rotate90CCW: return ObjectTransforms.rotate90CCW(rect, in: size)
        case .flipHorizontal: return ObjectTransforms.flipHorizontal(rect, in: size)
        case .flipVertical: return ObjectTransforms.flipVertical(rect, in: size)
        }
    }

    static func reorientBackground(
        _ background: BackgroundState, _ orientation: ObjectTransforms.Orientation
    ) -> BackgroundState {
        guard case .styled(var style) = background else {
            return background
        }
        let offsetX = style.contentOffsetX
        let offsetY = style.contentOffsetY
        switch orientation {
        case .rotate90CW:
            style.aspect = swapAspect(style.aspect)
            style.alignment = rotateAlignment(style.alignment)
            style.contentOffsetX = offsetY.map { -$0 }
            style.contentOffsetY = offsetX
        case .rotate90CCW:
            style.aspect = swapAspect(style.aspect)
            for _ in 0..<3 { style.alignment = rotateAlignment(style.alignment) }
            style.contentOffsetX = offsetY
            style.contentOffsetY = offsetX.map { -$0 }
        case .flipHorizontal:
            style.alignment = mirrorHorizontal(style.alignment)
            style.contentOffsetX = offsetX.map { -$0 }
        case .flipVertical:
            style.alignment = mirrorVertical(style.alignment)
            style.contentOffsetY = offsetY.map { -$0 }
        }
        return .styled(style)
    }

    private static func swapAspect(_ aspect: BackgroundAspect) -> BackgroundAspect {
        switch aspect {
        case .content: return .content
        case .square: return .square
        case .ratio(let width, let height): return .ratio(width: height, height: width)
        }
    }

    private static func rotateAlignment(_ alignment: BackgroundAlignment) -> BackgroundAlignment {
        // 90° clockwise in top-left-origin space.
        switch alignment {
        case .topLeft: return .topRight
        case .topCenter: return .middleRight
        case .topRight: return .bottomRight
        case .middleLeft: return .topCenter
        case .center: return .center
        case .middleRight: return .bottomCenter
        case .bottomLeft: return .topLeft
        case .bottomCenter: return .middleLeft
        case .bottomRight: return .bottomLeft
        }
    }

    private static func mirrorHorizontal(_ alignment: BackgroundAlignment) -> BackgroundAlignment {
        switch alignment {
        case .topLeft: return .topRight
        case .topCenter: return .topCenter
        case .topRight: return .topLeft
        case .middleLeft: return .middleRight
        case .center: return .center
        case .middleRight: return .middleLeft
        case .bottomLeft: return .bottomRight
        case .bottomCenter: return .bottomCenter
        case .bottomRight: return .bottomLeft
        }
    }

    private static func mirrorVertical(_ alignment: BackgroundAlignment) -> BackgroundAlignment {
        switch alignment {
        case .topLeft: return .bottomLeft
        case .topCenter: return .bottomCenter
        case .topRight: return .bottomRight
        case .middleLeft: return .middleLeft
        case .center: return .center
        case .middleRight: return .middleRight
        case .bottomLeft: return .topLeft
        case .bottomCenter: return .topCenter
        case .bottomRight: return .topRight
        }
    }

    // MARK: - Crop

    /// Builds a crop command for `rect` (base coordinates, may extend
    /// past the base for expansion). Expansion fill defaults to the
    /// detected surrounding color, falling back to white.
    public static func crop(_ document: AnnotationDocument, to rect: CGRect) -> SetCanvasCommand? {
        let standard = rect.standardized
        guard standard.width >= 1, standard.height >= 1 else {
            return nil
        }
        let baseRect = CGRect(origin: .zero, size: document.baseSize)
        let expands = !baseRect.contains(standard)
        let fill: AnnotationColor
        if expands {
            fill = ExpandFillDetection.detect(in: document.baseImage) ?? AnnotationColor(red: 1, green: 1, blue: 1)
        } else {
            fill = document.canvas.expandFill
        }
        let after = CanvasState(cropRect: CodableRect(standard), expandFill: fill)
        return SetCanvasCommand(before: document.canvas, after: after)
    }

    // MARK: - Z-order

    public enum ZMove: Sendable {
        case front
        case back
        case forward
        case backward
    }

    /// Builds a reorder moving `id` within the non-counter stack.
    /// Counters always render on top and are untouched by z-moves.
    public static func move(_ document: AnnotationDocument, id: UUID, _ move: ZMove) -> ReorderObjectsCommand? {
        let ids = document.objects.map { $0.id }
        guard let index = ids.firstIndex(of: id) else {
            return nil
        }
        var next = ids
        next.remove(at: index)
        let insertion: Int
        switch move {
        case .front:
            insertion = next.count
        case .back:
            insertion = 0
        case .forward:
            insertion = min(index + 1, next.count)
        case .backward:
            insertion = max(index - 1, 0)
        }
        next.insert(id, at: insertion)
        guard next != ids else {
            return nil
        }
        return ReorderObjectsCommand(before: ids, after: next)
    }
}
