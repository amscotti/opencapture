import CoreGraphics
import Foundation
import OCBackground
import OCCore

/// Resizes the base raster and scales every object, redaction mask,
/// and background geometry under the single resize policy.
public struct ResizeDocumentCommand: AnnotationCommand, Sendable {
    public let beforeBase: CGImage
    public let afterBase: CGImage
    public let beforeObjects: [AnnotationObject]
    public let afterObjects: [AnnotationObject]
    public let beforeCanvas: CanvasState
    public let afterCanvas: CanvasState
    public let beforeBackground: BackgroundState
    public let afterBackground: BackgroundState
    public var label: String { "Resize" }

    public init(
        beforeBase: CGImage, afterBase: CGImage,
        beforeObjects: [AnnotationObject], afterObjects: [AnnotationObject],
        beforeCanvas: CanvasState, afterCanvas: CanvasState,
        beforeBackground: BackgroundState, afterBackground: BackgroundState
    ) {
        self.beforeBase = beforeBase
        self.afterBase = afterBase
        self.beforeObjects = beforeObjects
        self.afterObjects = afterObjects
        self.beforeCanvas = beforeCanvas
        self.afterCanvas = afterCanvas
        self.beforeBackground = beforeBackground
        self.afterBackground = afterBackground
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.baseImage = afterBase
        document.objects = afterObjects
        document.canvas = afterCanvas
        document.background = afterBackground
        document.touch(sourceChanged: true)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.baseImage = beforeBase
        document.objects = beforeObjects
        document.canvas = beforeCanvas
        document.background = beforeBackground
        document.touch(sourceChanged: true)
    }
}

/// Rotates or flips the base raster and every object's geometry.
public struct ReorientDocumentCommand: AnnotationCommand, Sendable {
    public let orientation: ObjectTransforms.Orientation
    public let beforeBase: CGImage
    public let afterBase: CGImage
    public let beforeObjects: [AnnotationObject]
    public let afterObjects: [AnnotationObject]
    public let beforeCanvas: CanvasState
    public let afterCanvas: CanvasState
    public let beforeBackground: BackgroundState
    public let afterBackground: BackgroundState
    public var label: String {
        switch orientation {
        case .rotate90CW, .rotate90CCW: return "Rotate"
        case .flipHorizontal, .flipVertical: return "Flip"
        }
    }

    public init(
        orientation: ObjectTransforms.Orientation,
        beforeBase: CGImage, afterBase: CGImage,
        beforeObjects: [AnnotationObject], afterObjects: [AnnotationObject],
        beforeCanvas: CanvasState, afterCanvas: CanvasState,
        beforeBackground: BackgroundState, afterBackground: BackgroundState
    ) {
        self.orientation = orientation
        self.beforeBase = beforeBase
        self.afterBase = afterBase
        self.beforeObjects = beforeObjects
        self.afterObjects = afterObjects
        self.beforeCanvas = beforeCanvas
        self.afterCanvas = afterCanvas
        self.beforeBackground = beforeBackground
        self.afterBackground = afterBackground
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.baseImage = afterBase
        document.objects = afterObjects
        document.canvas = afterCanvas
        document.background = afterBackground
        document.touch(sourceChanged: true)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.baseImage = beforeBase
        document.objects = beforeObjects
        document.canvas = beforeCanvas
        document.background = beforeBackground
        document.touch(sourceChanged: true)
    }
}
