import CoreGraphics
import Foundation
import OCBackground
import OCCore

/// Canvas state: the crop rect in base-image coordinates plus the fill
/// used where the canvas extends past the base. The crop rect may start
/// outside the base or exceed it (canvas expansion); the renderer fills
/// out-of-base regions with `expandFill`.
public struct CanvasState: Sendable, Hashable, Equatable, Codable {
    /// Crop rect in top-left-origin base pixels. Identity (no crop) is
    /// the full base rect.
    public var cropRect: CodableRect
    public var expandFill: AnnotationColor

    public init(cropRect: CodableRect, expandFill: AnnotationColor = AnnotationColor(red: 1, green: 1, blue: 1)) {
        self.cropRect = cropRect
        self.expandFill = expandFill
    }

    public static func identity(baseSize: CGSize) -> CanvasState {
        CanvasState(cropRect: CodableRect(CGRect(origin: .zero, size: baseSize)))
    }
}

/// Background state: either no background (transparent surroundings)
/// or a styled background rendered under the flattened content.
public enum BackgroundState: Sendable, Hashable, Equatable, Codable {
    case none
    case styled(BackgroundStyle)

    public var style: BackgroundStyle? {
        if case .styled(let style) = self {
            return style
        }
        return nil
    }
}

/// Non-destructive annotation document: an immutable base image plus
/// ordered objects, canvas state, and background state. Mutations go
/// through `AnnotationCommand`s on a `CommandStack`; the struct itself
/// is a value snapshot, so undo is structural, never a re-render.
///
/// `revision` bumps on every committed command; `savedRevision` marks
/// the last persisted state. The document is dirty when they differ.
/// `sourceRevision` identifies the current base/canvas pixels for the
/// highlighter's cached text-bound detection.
public struct AnnotationDocument: Sendable {
    public var baseImage: CGImage
    public var objects: [AnnotationObject]
    public var canvas: CanvasState
    public var background: BackgroundState
    /// Combined-image assets keyed by asset filename.
    public var imageAssets: [String: CGImage]
    /// Next counter number (auto-increment source).
    public var nextCounterNumber: Int
    public var revision: UInt64
    public var savedRevision: UInt64
    public var sourceRevision: UInt64
    private var savedSnapshot: SavedSnapshot?
    private var recoveredSinceSave: Bool = false

    public init(
        baseImage: CGImage,
        objects: [AnnotationObject] = [],
        canvas: CanvasState? = nil,
        background: BackgroundState = .none,
        imageAssets: [String: CGImage] = [:],
        nextCounterNumber: Int = 1
    ) {
        self.baseImage = baseImage
        self.objects = objects
        self.canvas = canvas ?? CanvasState.identity(baseSize: CGSize(width: baseImage.width, height: baseImage.height))
        self.background = background
        self.imageAssets = imageAssets
        self.nextCounterNumber = nextCounterNumber
        self.revision = 0
        self.savedRevision = 0
        self.sourceRevision = 1
        self.savedSnapshot = SavedSnapshot(self)
    }

    public var isDirty: Bool {
        if recoveredSinceSave {
            return true
        }
        if let savedSnapshot {
            return !savedSnapshot.matches(self)
        }
        return revision != savedRevision
    }

    public var baseSize: CGSize {
        CGSize(width: baseImage.width, height: baseImage.height)
    }

    public func object(id: UUID) -> AnnotationObject? {
        objects.first { $0.id == id }
    }

    public func indexOfObject(id: UUID) -> Int? {
        objects.firstIndex { $0.id == id }
    }

    /// Objects in render order: array order with counters pinned on
    /// top. Unknown objects are skipped (preserved, never rendered).
    public var renderOrder: [AnnotationObject] {
        let regular = objects.filter { !$0.isCounter && !$0.isUnknown }
        let counters = objects.filter { $0.isCounter }
        return regular + counters
    }

    /// Union of the crop rect and every known object's bounds: the
    /// auto-expanding canvas extent in base coordinates.
    public var contentExtent: CGRect {
        var extent = canvas.cropRect.cgRect
        for object in objects {
            if let bounds = object.bounds {
                extent = extent.union(bounds)
            }
        }
        return extent
    }

    mutating func touch(sourceChanged: Bool) {
        revision &+= 1
        if sourceChanged {
            sourceRevision &+= 1
        }
    }

    public mutating func markSaved() {
        savedRevision = revision
        recoveredSinceSave = false
        savedSnapshot = SavedSnapshot(self)
    }

    /// Recovery opens unsaved work rather than an accepted saved revision;
    /// closing it must go through the document's normal save/discard path.
    public mutating func markRecovered() {
        touch(sourceChanged: false)
        recoveredSinceSave = true
    }
}

private struct SavedSnapshot: @unchecked Sendable {
    let baseImage: CGImage
    let objects: [AnnotationObject]
    let canvas: CanvasState
    let background: BackgroundState
    let imageAssetIDs: [String: ObjectIdentifier]
    let nextCounterNumber: Int

    init(_ document: AnnotationDocument) {
        self.baseImage = document.baseImage
        self.objects = document.objects
        self.canvas = document.canvas
        self.background = document.background
        self.imageAssetIDs = document.imageAssets.mapValues { ObjectIdentifier($0) }
        self.nextCounterNumber = document.nextCounterNumber
    }

    func matches(_ document: AnnotationDocument) -> Bool {
        guard baseImage === document.baseImage,
            objects == document.objects,
            canvas == document.canvas,
            background == document.background,
            nextCounterNumber == document.nextCounterNumber,
            imageAssetIDs.count == document.imageAssets.count
        else {
            return false
        }
        for (key, identifier) in imageAssetIDs {
            guard let asset = document.imageAssets[key], ObjectIdentifier(asset) == identifier else {
                return false
            }
        }
        return true
    }
}

extension AnnotationObject {
    var isUnknown: Bool {
        if case .unknown = self {
            return true
        }
        return false
    }
}

/// Surrounding-background color detection for canvas expansion: samples
/// the base image's edge pixels and returns the most common color.
public enum ExpandFillDetection {
    public static func detect(in image: CGImage, sampleStride: Int = 8) -> AnnotationColor? {
        guard
            let data = image.dataProvider?.data as Data?,
            image.bitsPerComponent == 8,
            image.bitsPerPixel == 32,
            image.width > 0,
            image.height > 0,
            let layout = BitmapByteLayout.rgba32(
                alphaInfo: image.alphaInfo, bitmapInfo: image.bitmapInfo)
        else {
            return nil
        }
        let grid = EdgeGrid(
            width: image.width, height: image.height,
            bytesPerRow: image.bytesPerRow, layout: layout,
            stride: max(sampleStride, 1))
        guard let bestKey = grid.dominantKey(in: data) else {
            return nil
        }
        func expand(_ nibble: Int) -> Double {
            Double(nibble * 16 + 8) / 255.0
        }
        return AnnotationColor(
            red: expand((bestKey >> 8) & 0xF),
            green: expand((bestKey >> 4) & 0xF),
            blue: expand(bestKey & 0xF))
    }
}

/// Edge-pixel voter over a 32-bit image: quantizes to 4 bits per
/// channel so near-identical edge pixels vote together.
private struct EdgeGrid {
    var width: Int
    var height: Int
    var bytesPerRow: Int
    var layout: BitmapByteLayout
    var stride: Int

    func dominantKey(in data: Data) -> Int? {
        var votes: [Int: Int] = [:]
        var bestKey = 0
        var bestVotes = 0
        func vote(red: UInt8, green: UInt8, blue: UInt8) {
            let key = (Int(red >> 4) << 8) | (Int(green >> 4) << 4) | Int(blue >> 4)
            let count = (votes[key] ?? 0) + 1
            votes[key] = count
            if count > bestVotes {
                bestVotes = count
                bestKey = key
            }
        }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                return
            }
            func pixel(column: Int, row: Int) {
                let offset = row * bytesPerRow + column * 4
                guard offset >= 0, offset + 3 < raw.count else {
                    return
                }
                let address = base.advanced(by: offset)
                let red = address.advanced(by: layout.red).load(as: UInt8.self)
                let green = address.advanced(by: layout.green).load(as: UInt8.self)
                let blue = address.advanced(by: layout.blue).load(as: UInt8.self)
                vote(red: red, green: green, blue: blue)
            }
            var column = 0
            while column < width {
                pixel(column: column, row: 0)
                pixel(column: column, row: height - 1)
                column += stride
            }
            var row = stride
            while row < height - 1 {
                pixel(column: 0, row: row)
                pixel(column: width - 1, row: row)
                row += stride
            }
        }
        return bestVotes > 0 ? bestKey : nil
    }
}
