import CoreGraphics
import Foundation

/// One sampled pixel: 0–1 RGB plus brightness.
struct SampledPixel {
    var red: Double
    var green: Double
    var blue: Double
    var brightness: Double
}

/// Top-left pixel sampling over composited frames.
enum PixelSampler {
    /// Samples one top-left pixel as 0–1 RGB plus brightness. Nil
    /// when the image cannot be read as 32-bit pixels.
    static func sample(_ image: CGImage, x pointX: Int, y pointY: Int) -> SampledPixel? {
        guard
            pointX >= 0, pointY >= 0, pointX < image.width, pointY < image.height,
            let data = image.dataProvider?.data as Data?,
            image.bitsPerPixel == 32
        else {
            return nil
        }
        let bytesPerRow = image.bytesPerRow
        let offset = pointY * bytesPerRow + pointX * 4
        guard offset + 3 < data.count else {
            return nil
        }
        // sRGB 32-bit pixels read back as RGBA in these fixtures.
        let red = Double(data[offset]) / 255
        let green = Double(data[offset + 1]) / 255
        let blue = Double(data[offset + 2]) / 255
        return SampledPixel(red: red, green: green, blue: blue, brightness: (red + green + blue) / 3)
    }

    /// Counts pixels whose channels differ by more than tolerance.
    /// Nil-safe: returns 0 when the images cannot be compared.
    static func differingPixelCount(_ first: CGImage, _ second: CGImage, tolerance: Double = 0.05) -> Int {
        guard
            first.width == second.width, first.height == second.height,
            let dataA = first.dataProvider?.data as Data?,
            let dataB = second.dataProvider?.data as Data?,
            first.bitsPerPixel == 32, second.bitsPerPixel == 32,
            first.bytesPerRow == second.bytesPerRow
        else {
            return 0
        }
        let threshold = Int(tolerance * 255)
        var count = 0
        for index in stride(from: 0, to: min(dataA.count, dataB.count), by: 4) {
            let delta =
                abs(Int(dataA[index]) - Int(dataB[index]))
                + abs(Int(dataA[index + 1]) - Int(dataB[index + 1]))
                + abs(Int(dataA[index + 2]) - Int(dataB[index + 2]))
            if delta > threshold {
                count += 1
            }
        }
        return count
    }
}
