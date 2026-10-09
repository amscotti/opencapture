import CoreGraphics
import Foundation
import OCCapture
import Testing

/// Pins the image-orientation contract every crop/stitch/composite in
/// this module relies on: CGImage pixel space has a top-left origin,
/// memory row 0 is the top row, and `cropping(to:)` honors that origin.
private struct StripedImage {
    let image: CGImage
    let bytesPerRow: Int
    let data: Data
}

@Suite struct OrientationContractTests {
    /// Four rows filled bottom-up in user space (row 0 at the bottom).
    private static func stripedImage() -> StripedImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: 4, height: 4,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        for row in 0..<4 {
            let level = CGFloat(row) / 3.0
            guard let fill = CGColor(colorSpace: space, components: [level, level, level, 1]) else {
                return nil
            }
            context.setFillColor(fill)
            context.fill(CGRect(x: 0, y: row, width: 4, height: 1))
        }
        guard let image = context.makeImage(), let data = image.dataProvider?.data as Data? else {
            return nil
        }
        return StripedImage(image: image, bytesPerRow: image.bytesPerRow, data: data)
    }

    private static func firstByte(of image: CGImage) -> UInt8? {
        guard let data = image.dataProvider?.data as Data?, !data.isEmpty else {
            return nil
        }
        return data.withUnsafeBytes { $0.load(as: UInt8.self) }
    }

    @Test func memoryRowZeroIsTheTopRow() throws {
        let striped = try #require(Self.stripedImage())
        // User-space top row (level 3/3 = white) is stored first.
        let top = striped.data.withUnsafeBytes { $0.load(as: UInt8.self) }
        #expect(top == 255)
        let bottom = striped.data.withUnsafeBytes { $0.load(fromByteOffset: 3 * striped.bytesPerRow, as: UInt8.self) }
        #expect(bottom == 0)
    }

    @Test func croppingToUsesTopLeftOrigin() throws {
        let striped = try #require(Self.stripedImage())
        let cropped = try #require(striped.image.cropping(to: CGRect(x: 0, y: 0, width: 4, height: 1)))
        #expect(Self.firstByte(of: cropped) == 255)
    }

    @Test func imageCropSelectsTopRows() throws {
        let striped = try #require(Self.stripedImage())
        let cropped = try #require(
            ImageCrop.crop(striped.image, toQuartzPixels: CGRect(x: 0, y: 0, width: 4, height: 1)))
        #expect(cropped.height == 1)
        #expect(Self.firstByte(of: cropped) == 255)
        let bottom = try #require(
            ImageCrop.crop(striped.image, toQuartzPixels: CGRect(x: 0, y: 3, width: 4, height: 1)))
        #expect(Self.firstByte(of: bottom) == 0)
    }

    @Test func plainRectMapsTopLeftToUserSpace() {
        // In a 100-tall canvas, top-left placement (10, 20, 30x40)
        // occupies user-space y 40..<80.
        #expect(
            ImageCrop.plainRect(CGRect(x: 10, y: 20, width: 30, height: 40), canvasHeight: 100)
                == CGRect(x: 10, y: 40, width: 30, height: 40))
    }
}
