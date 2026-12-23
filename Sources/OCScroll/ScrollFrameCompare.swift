import CoreGraphics
import Foundation

/// Same-frame detection for no-progress and slow-redraw handling. A
/// handful of changed pixels (a blinking cursor, a live clock) must
/// not read as scrolled content.
public enum FrameComparator {
    /// True when the frames match closely enough to be the same
    /// moment: mean sampled difference at or under one gray level.
    public static func areSameFrame(_ first: CGImage, _ second: CGImage) -> Bool {
        guard first.width == second.width, first.height == second.height else {
            return false
        }
        guard let prevPlane = LuminancePlane.make(from: first),
            let nextPlane = LuminancePlane.make(from: second)
        else {
            return false
        }
        return areSameFrame(prevPlane, nextPlane)
    }

    static func areSameFrame(_ prevPlane: LuminancePlane, _ nextPlane: LuminancePlane) -> Bool {
        let width = prevPlane.width
        let height = prevPlane.height
        guard width == nextPlane.width, height == nextPlane.height else {
            return false
        }
        let strideX = max(1, width / 160)
        let strideY = max(1, height / 160)
        var sum = 0
        var count = 0
        prevPlane.pixels.withUnsafeBufferPointer { prevBuf in
            nextPlane.pixels.withUnsafeBufferPointer { nextBuf in
                guard let prevPtr = prevBuf.baseAddress, let nextPtr = nextBuf.baseAddress else {
                    return
                }
                var row = 0
                while row < height {
                    let rowOffset = row * width
                    var column = 0
                    while column < width {
                        let prevSample = Int(prevPtr[rowOffset + column])
                        let nextSample = Int(nextPtr[rowOffset + column])
                        sum += prevSample > nextSample ? prevSample - nextSample : nextSample - prevSample
                        count += 1
                        column += strideX
                    }
                    row += strideY
                }
            }
        }
        guard count > 0 else {
            return false
        }
        return Double(sum) / Double(count) <= 1
    }
}
