import CoreGraphics
import Foundation
import OCCore

/// One stitch input: full-frame pixels plus the geometry they cover.
/// Live captures and frozen frames share this shape, so both paths use
/// the same stitch implementation.
public struct StitchSource: Sendable, Equatable {
    public let image: CGImage
    /// Coverage in Quartz desktop points.
    public let frameQuartzPoints: CGRect
    public let scale: OCScale

    public init(image: CGImage, frameQuartzPoints: CGRect, scale: OCScale) {
        self.image = image
        self.frameQuartzPoints = frameQuartzPoints
        self.scale = scale
    }
}

/// Pure area stitching: crops each source to the selection intersection
/// and draws the tiles onto one output canvas at the selection's single
/// output scale. Tile positions derive from desktop geometry, so tiles
/// abut without gaps or duplicates.
public enum AreaStitch {
    public static func stitch(sources: [StitchSource], selection: SpanningSelection) -> CGImage? {
        let outputBounds = OCGeometry.outputPixels(for: selection)
        let width = Int(outputBounds.width.rounded(.up))
        let height = Int(outputBounds.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let profile = OCColorPolicy.selectSpanningOutput(sources: sources.map { $0.image.colorSpace })
        var space = OCColorPolicy.outputSpace(for: profile)
        if space == nil, profile == .other, let first = sources.compactMap({ $0.image.colorSpace }).first {
            // CAP-15: the actual source profile wins over a silent
            // sRGB fallback. Displays report ICC profiles whose names
            // do not classify (`kCGColorSpaceDisplayP3` etc.); stitching
            // them into sRGB silently converted wide-gamut pixels.
            space = first
        }
        guard let context = PlainContext.make(width: width, height: height, space: space) else {
            return nil
        }
        let canvasHeight = CGFloat(height)
        context.interpolationQuality = .high
        for source in sources {
            draw(
                source: source, selection: selection, outputOrigin: outputBounds.origin, canvasHeight: canvasHeight,
                in: context)
        }
        return context.makeImage()
    }

    private static func draw(
        source: StitchSource, selection: SpanningSelection, outputOrigin: CGPoint, canvasHeight: CGFloat,
        in context: CGContext
    ) {
        let intersection = selection.rectPoints.intersection(source.frameQuartzPoints)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return
        }
        guard let tile = cropTile(source: source, intersection: intersection) else {
            return
        }
        let placed = OCGeometry.mapToOutput(intersection, selection: selection, outputOrigin: outputOrigin)
        context.draw(tile, in: ImageCrop.plainRect(placed, canvasHeight: canvasHeight))
    }

    /// Crops the intersection from the source image. The crop rect is
    /// derived proportionally from the image's actual size, so SCK
    /// sizing drift can never misalign the tile.
    private static func cropTile(source: StitchSource, intersection: CGRect) -> CGImage? {
        let frame = source.frameQuartzPoints
        guard frame.width > 0, frame.height > 0 else {
            return nil
        }
        let scaleX = CGFloat(source.image.width) / frame.width
        let scaleY = CGFloat(source.image.height) / frame.height
        let crop = CGRect(
            x: (intersection.minX - frame.minX) * scaleX,
            y: (intersection.minY - frame.minY) * scaleY,
            width: intersection.width * scaleX,
            height: intersection.height * scaleY)
        return ImageCrop.crop(source.image, toQuartzPixels: crop)
    }
}
