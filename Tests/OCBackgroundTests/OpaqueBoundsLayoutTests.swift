import CoreGraphics
import Foundation
import OCBackground
import Testing

@Suite struct OpaqueBoundsLayoutTests {
    private func image(bgra: Bool) throws -> CGImage {
        let width = 32
        let height = 32
        var bytes = Data(repeating: 0, count: width * height * 4)
        for row in 3..<8 {
            for column in 4..<11 {
                let start = (row * width + column) * 4
                bytes[start + (bgra ? 2 : 0)] = 255
                bytes[start + 3] = 255
            }
        }
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let layout =
            bgra
            ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue
        return try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    @Test func rawImageBoundsUseTopLeftRows() throws {
        #expect(OpaqueBounds.of(image: try image(bgra: false)) == CGRect(x: 4, y: 3, width: 7, height: 5))
    }

    @Test func screenCaptureByteOrderDoesNotConfuseBlueWithAlpha() throws {
        #expect(OpaqueBounds.of(image: try image(bgra: true)) == CGRect(x: 4, y: 3, width: 7, height: 5))
    }
}
