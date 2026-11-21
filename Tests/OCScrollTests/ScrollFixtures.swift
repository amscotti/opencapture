import CoreGraphics
import Foundation
import OCScroll
import Testing

/// Deterministic scroll fixtures: every pixel derives from seeded
/// generators — no fonts, no bundles, no display needed. Content is
/// deliberately aperiodic: mod-arithmetic carriers repeat exactly
/// (a 96-row repeat reads as ambiguity, correctly), so row/column
/// bases and line lengths come from this LCG instead.
struct FixtureLCG {
    var state: UInt64

    mutating func next(bound: Int) -> Int {
        state = state &* 6_364_136_223_846_796_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}

/// One painted pixel: a struct instead of a triple so the paint
/// closure stays a two-place function of column and row.
struct FixturePixel {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(gray: UInt8) {
        self.init(red: gray, green: gray, blue: gray)
    }
}

enum ScrollFixtures {
    static func pixelImage(
        width: Int, height: Int, space: CGColorSpace? = nil, paint: (Int, Int) -> FixturePixel
    ) -> CGImage? {
        guard width > 0, height > 0 else {
            return nil
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let painted = paint(column, row)
                let base = (row * width + column) * 4
                pixels[base] = painted.red
                pixels[base + 1] = painted.green
                pixels[base + 2] = painted.blue
                pixels[base + 3] = 255
            }
        }
        guard let colorSpace = space ?? CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        guard
            let provider = CGDataProvider(
                data: Data(pixels) as CFData)
        else {
            return nil
        }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Textured page with aperiodic row/column bases: line means
    /// jump randomly per line (strong 1-D signal on both axes, like
    /// real page density), while the low bits add 2-D texture (like
    /// text columns). A pure coordinate hash has near-uniform line
    /// means and is unmatchable by design — this is not that.
    static func texturedPage(width: Int, height: Int, space: CGColorSpace? = nil) -> CGImage? {
        var rng = FixtureLCG(state: 0x5EED)
        let rowBase = (0..<height).map { _ in 16 + rng.next(bound: 224) }
        let colBase = (0..<width).map { _ in rng.next(bound: 128) }
        return pixelImage(width: width, height: height, space: space) { column, row in
            let tex = ((column &* 73 &+ (column &* row) &* 37) & 0xF) - 8
            let value = UInt8(min(max(rowBase[row] / 2 + colBase[column] / 2 + tex, 0), 255))
            return FixturePixel(red: value, green: 255 &- value, blue: UInt8((Int(value) &* 3) & 0xFF))
        }
    }

    /// Text-like page: dark bars of aperiodic length on light rows,
    /// one line every 14 pixels. Random lengths break line-pitch
    /// periodicity so alignment is unique.
    static func textPage(width: Int, height: Int) -> CGImage? {
        var rng = FixtureLCG(state: 0x7E57)
        let lengths = (0..<(height / 14 + 1)).map { _ in 40 + rng.next(bound: 110) }
        return pixelImage(width: width, height: height) { column, row in
            let lineIndex = row / 14
            let inLine = row % 14 >= 4 && row % 14 < 7 && row >= 4
            let length = min(lengths[lineIndex], width - 11)
            if inLine, column >= 10, column < 10 + length {
                return FixturePixel(gray: 30)
            }
            return FixturePixel(gray: 240)
        }
    }

    /// Overwrites the top `rows` of `frame` with a fixed header
    /// pattern shared by every frame: the sticky-header simulation.
    /// The default header is low-contrast against the text page; a
    /// dark background forces the plain search to fail so the sticky
    /// path must find the joint.
    static func withHeader(_ frame: CGImage, rows: Int, background: CGFloat = 200 / 255) -> CGImage? {
        guard let context = contextLike(frame) else {
            return nil
        }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        context.setFillColor(gray: background, alpha: 1)
        context.fill(CGRect(x: 0, y: frame.height - rows, width: frame.width, height: rows))
        context.setFillColor(gray: background > 0.5 ? 40 / 255 : 240 / 255, alpha: 1)
        context.fill(CGRect(x: 8, y: frame.height - rows + 4, width: frame.width - 16, height: 6))
        context.fill(CGRect(x: 8, y: frame.height - rows + 18, width: frame.width - 32, height: 6))
        return context.makeImage()
    }

    /// Paints a solid rect (top-left origin) over a frame: the
    /// occlusion/tooltip simulation.
    static func occlude(_ frame: CGImage, rect: CGRect, value: UInt8) -> CGImage? {
        guard let context = contextLike(frame) else {
            return nil
        }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let flipped = CGRect(
            x: rect.minX, y: CGFloat(frame.height) - rect.maxY, width: rect.width, height: rect.height)
        context.setFillColor(
            red: CGFloat(value) / 255, green: CGFloat(value) / 255, blue: CGFloat(value) / 255, alpha: 1)
        context.fill(flipped)
        return context.makeImage()
    }

    /// Shifts frame content laterally by `deltaX` (positive moves
    /// content right), filling the exposed edge with mid-gray.
    static func shifted(_ frame: CGImage, deltaX: Int) -> CGImage? {
        guard let context = contextLike(frame) else {
            return nil
        }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        context.draw(frame, in: CGRect(x: deltaX, y: 0, width: frame.width, height: frame.height))
        return context.makeImage()
    }

    /// Adds `delta` (clamped) to every RGB channel of the left half
    /// of `frame`: a deterministic occlusion whose whole/half scores
    /// are exactly predictable (the halves split columns).
    static func perturbLeftHalf(_ frame: CGImage, delta: Int) -> CGImage? {
        guard frame.bitsPerPixel == 32, frame.bitsPerComponent == 8,
            let provider = frame.dataProvider,
            let data = provider.data as Data?,
            data.count >= frame.height * frame.bytesPerRow
        else {
            return nil
        }
        var bytes = [UInt8](data)
        let rowBytes = frame.bytesPerRow
        for row in 0..<frame.height {
            for column in 0..<frame.width / 2 {
                for channel in 0..<3 {
                    let index = row * rowBytes + column * 4 + channel
                    bytes[index] = UInt8(min(max(Int(bytes[index]) + delta, 0), 255))
                }
            }
        }
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let rebuilt = CGDataProvider(data: Data(bytes) as CFData)
        else {
            return nil
        }
        return CGImage(
            width: frame.width, height: frame.height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: rebuilt, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Slices one frame (top-left origin) out of a page along `axis`.
    static func frame(of page: CGImage, offset: Int, length: Int, axis: ScrollAxis) -> CGImage? {
        if axis == .vertical {
            return page.cropping(to: CGRect(x: 0, y: offset, width: page.width, height: length))
        }
        return page.cropping(to: CGRect(x: offset, y: 0, width: length, height: page.height))
    }

    private static func contextLike(_ image: CGImage) -> CGContext? {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(
            data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

}
