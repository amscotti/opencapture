import CoreGraphics
import Foundation

/// Grayscale pixel plane for overlap search. Both frames pass through
/// the same conversion, so profile differences never bias the match.
struct LuminancePlane {
    var pixels: [UInt8]
    var width: Int
    var height: Int

    static func make(from image: CGImage) -> LuminancePlane? {
        guard image.width > 0, image.height > 0 else {
            return nil
        }
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else {
            return nil
        }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width, space: space,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard rendered else {
            return nil
        }
        return LuminancePlane(pixels: pixels, width: image.width, height: image.height)
    }

    func rowMeans() -> [Double] {
        var means = [Double](repeating: 0, count: height)
        let invWidth = 1.0 / Double(width)
        pixels.withUnsafeBufferPointer { buffer in
            guard let basePtr = buffer.baseAddress else { return }
            for row in 0..<height {
                let rowStart = basePtr + row * width
                var sum = 0
                for column in 0..<width {
                    sum += Int(rowStart[column])
                }
                means[row] = Double(sum) * invWidth
            }
        }
        return means
    }

    func columnMeans() -> [Double] {
        var means = [Double](repeating: 0, count: width)
        var sums = [Int](repeating: 0, count: width)
        pixels.withUnsafeBufferPointer { buffer in
            guard let basePtr = buffer.baseAddress else { return }
            for row in 0..<height {
                let rowStart = basePtr + row * width
                for column in 0..<width {
                    sums[column] += Int(rowStart[column])
                }
            }
        }
        let invHeight = 1.0 / Double(height)
        for column in 0..<width {
            means[column] = Double(sums[column]) * invHeight
        }
        return means
    }

    func signal(axis: ScrollAxis) -> [Double] {
        axis == .vertical ? rowMeans() : columnMeans()
    }
}
