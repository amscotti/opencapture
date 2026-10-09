import CoreGraphics
import Foundation

/// Crop aspect constraint. `.free` leaves the rect untouched; ratios
/// pin width/height while the user drags.
public enum CropAspect: Sendable, Hashable, Equatable {
    case free
    case square
    case ratio(width: Double, height: Double)

    public static let wide16x9 = CropAspect.ratio(width: 16, height: 9)
    public static let tall9x16 = CropAspect.ratio(width: 9, height: 16)
    public static let classic4x3 = CropAspect.ratio(width: 4, height: 3)
    public static let classic3x4 = CropAspect.ratio(width: 3, height: 4)
    public static let oneToOne = CropAspect.square

    public var ratio: Double? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .ratio(let width, let height):
            guard height > 0 else {
                return nil
            }
            return width / height
        }
    }
}

/// An in-progress crop gesture: the candidate rect plus its aspect
/// constraint. The model commits through `DocumentEdits.crop`, which
/// owns expansion-fill detection.
public struct CropSession: Sendable, Equatable {
    public var rect: CGRect
    public var aspect: CropAspect

    public init(rect: CGRect, aspect: CropAspect = .free) {
        self.rect = rect
        self.aspect = aspect
    }

    /// Constrains a drag candidate to the aspect, keeping the drag
    /// origin corner fixed.
    public static func constrain(_ rect: CGRect, to aspect: CropAspect, anchor: CGPoint) -> CGRect {
        guard let ratio = aspect.ratio, ratio > 0 else {
            return rect
        }
        let standard = rect.standardized
        var constrained = standard
        if standard.width / max(standard.height, 1) > ratio {
            constrained.size.width = standard.height * ratio
        } else {
            constrained.size.height = standard.width / ratio
        }
        // Keep the anchor corner fixed.
        if anchor.x > standard.midX {
            constrained.origin.x = standard.maxX - constrained.width
        }
        if anchor.y > standard.midY {
            constrained.origin.y = standard.maxY - constrained.height
        }
        return constrained
    }
}
