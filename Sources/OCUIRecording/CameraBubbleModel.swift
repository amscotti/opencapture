import CoreGraphics
import Foundation
import OCCore
import Observation

/// Live camera bubble state (REC-06): the latest preview frame plus
/// the shape/mirror/size the monitor renders. The app pushes tap
/// previews into this model and resizes it from the bubble panel;
/// the view only renders it.
@Observable @MainActor
public final class CameraBubbleModel {
    /// Smallest/largest bubble widths in points.
    public static let minSize: Double = 96
    public static let maxSize: Double = 480

    public private(set) var frame: CGImage?
    public private(set) var shape: CameraBubbleShape
    public private(set) var mirrored: Bool
    public private(set) var size: Double

    /// Incremental drag translation in SwiftUI points (right/down positive).
    public var onDrag: ((CGVector) -> Void)?
    public var onToggleFullscreen: (() -> Void)?
    /// When hosted inside an AppKit bubble panel, the hosting view tracks
    /// screen-space mouse drags so moving the panel does not feed back
    /// into SwiftUI's global gesture space.
    public var usesHostWindowDrag: Bool = false

    public init(
        frame: CGImage? = nil,
        shape: CameraBubbleShape = .circle,
        mirrored: Bool = true,
        size: Double = 160
    ) {
        self.frame = frame
        self.shape = shape
        self.mirrored = mirrored
        self.size = Self.clamp(size)
    }

    public func setFrame(_ frame: CGImage?) {
        self.frame = frame
    }

    public func setFraming(shape: CameraBubbleShape, mirrored: Bool) {
        self.shape = shape
        self.mirrored = mirrored
    }

    public func setSize(_ size: Double) {
        self.size = Self.clamp(size)
    }

    public func drag(by translation: CGVector) {
        onDrag?(translation)
    }

    public func toggleFullscreen() {
        onToggleFullscreen?()
    }

    public static func clamp(_ size: Double) -> Double {
        min(max(size, minSize), maxSize)
    }
}
