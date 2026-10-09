import CoreGraphics
import Foundation
import OCCore

/// Stored frozen frames (CAP-08). The session controller populates the
/// store before the overlay/input transition; capture paths crop these
/// pixels and never recapture a later moment.
public actor FrozenFrameStore {
    private var frames: [FrozenSourceKey: FrozenFrame] = [:]

    public init() {}

    public func store(_ frame: FrozenFrame) {
        frames[frame.key] = frame
    }

    public func frame(for key: FrozenSourceKey) -> FrozenFrame? {
        frames[key]
    }

    public func remove(for key: FrozenSourceKey) {
        frames[key] = nil
    }

    public func removeAll() {
        frames.removeAll()
    }

    public var count: Int {
        frames.count
    }
}

/// Pure frozen-frame extraction: crops a selection from one stored
/// display frame. `selectionQuartzPoints` is the selection in Quartz
/// desktop points; the frame's coverage anchors it to stored pixels.
enum FrozenCrop {
    static func cropArea(_ frame: FrozenFrame, selectionQuartzPoints: CGRect) -> CGImage? {
        let factor = CGFloat(frame.scale.pixelsPerPoint)
        let relative = CGRect(
            x: (selectionQuartzPoints.minX - frame.coveragePoints.minX) * factor,
            y: (selectionQuartzPoints.minY - frame.coveragePoints.minY) * factor,
            width: selectionQuartzPoints.width * factor,
            height: selectionQuartzPoints.height * factor)
        return ImageCrop.crop(frame.image, toQuartzPixels: relative)
    }
}
