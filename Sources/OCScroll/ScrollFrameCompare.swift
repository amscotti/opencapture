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
        let strideX = max(1, prevPlane.width / 160)
        let strideY = max(1, prevPlane.height / 160)
        var sum = 0
        var count = 0
        var row = 0
        while row < prevPlane.height {
            var column = 0
            while column < prevPlane.width {
                let index = row * prevPlane.width + column
                let delta =
                    prevPlane.pixels[index] > nextPlane.pixels[index]
                    ? prevPlane.pixels[index] - nextPlane.pixels[index]
                    : nextPlane.pixels[index] - prevPlane.pixels[index]
                sum += Int(delta)
                count += 1
                column += strideX
            }
            row += strideY
        }
        guard count > 0 else {
            return false
        }
        return Double(sum) / Double(count) <= 1
    }
}
