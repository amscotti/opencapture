import Foundation
import Testing

// MARK: - AppIcon asset completeness (release gate)

// The release ships a tested legacy AppIcon set for macOS 14/15. A
// filename match alone is not acceptance: every Contents.json entry
// must resolve to a real PNG at exactly size × scale pixels.

enum AppIconChecks {
    static let setDir = "App/Assets.xcassets/AppIcon.appiconset"

    struct Entry: Decodable {
        let filename: String?
        let idiom: String
        let scale: String
        let size: String
    }

    struct Contents: Decodable {
        let images: [Entry]
    }

    /// Pixel dimensions from a PNG IHDR, or nil when the data is not
    /// a PNG. Pure header parse: magic (8) + length (4) + "IHDR" (4)
    /// + width (4 BE) + height (4 BE).
    static func pngDimensions(_ data: Data) -> (width: Int, height: Int)? {
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count >= 24, data.prefix(8).elementsEqual(magic) else {
            return nil
        }
        let width = data[16..<20].reduce(0) { ($0 << 8) | Int($1) }
        let height = data[20..<24].reduce(0) { ($0 << 8) | Int($1) }
        guard width > 0, height > 0 else {
            return nil
        }
        return (width, height)
    }

    /// Expected pixel side for a `size`/`scale` pair like
    /// ("128x128", "2x") → 256.
    static func expectedPixels(size: String, scale: String) -> Int? {
        let side = size.split(separator: "x").first.flatMap { Int($0) }
        let factor = Int(scale.trimmingSuffix("x"))
        guard let side, let factor, side > 0, factor > 0 else {
            return nil
        }
        return side * factor
    }
}

@Suite struct AppIconTests {
    @Test func appIconSetIsComplete() throws {
        let root = RepoLayout.root
        let contentsURL = root.appendingPathComponent("\(AppIconChecks.setDir)/Contents.json", isDirectory: false)
        let contents = try JSONDecoder().decode(
            AppIconChecks.Contents.self, from: Data(contentsOf: contentsURL))
        #expect(!contents.images.isEmpty)
        var covered: Set<String> = []
        for entry in contents.images {
            #expect(entry.idiom == "mac")
            let filename = try #require(entry.filename, "AppIcon entry \(entry.size)@\(entry.scale) names no file")
            let pixels = try #require(
                AppIconChecks.expectedPixels(size: entry.size, scale: entry.scale),
                "unparseable size/scale \(entry.size)@\(entry.scale)")
            let data = try Data(
                contentsOf: root.appendingPathComponent(
                    "\(AppIconChecks.setDir)/\(filename)", isDirectory: false))
            let dimensions = try #require(
                AppIconChecks.pngDimensions(data), "\(filename) is not a readable PNG")
            #expect(dimensions.width == pixels, "\(filename) width \(dimensions.width) != \(pixels)")
            #expect(dimensions.height == pixels, "\(filename) height \(dimensions.height) != \(pixels)")
            covered.insert("\(entry.size)@\(entry.scale)")
        }
        let required: Set<String> = [
            "16x16@1x", "16x16@2x", "32x32@1x", "32x32@2x", "128x128@1x",
            "128x128@2x", "256x256@1x", "256x256@2x", "512x512@1x", "512x512@2x",
        ]
        #expect(required.isSubset(of: covered), "missing AppIcon entries \(required.subtracting(covered))")
    }
}

@Suite struct AppIconCheckerTests {
    @Test func pngHeaderParsesIHDR() {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += [0x00, 0x00, 0x00, 0x0D]
        bytes += [0x49, 0x48, 0x44, 0x52]
        bytes += [0x00, 0x00, 0x01, 0x00]
        bytes += [0x00, 0x00, 0x01, 0x00]
        let dimensions = AppIconChecks.pngDimensions(Data(bytes))
        #expect(dimensions?.width == 256)
        #expect(dimensions?.height == 256)
        #expect(AppIconChecks.pngDimensions(Data([0x89, 0x50])) == nil)
        #expect(AppIconChecks.pngDimensions(Data(repeating: 0, count: 32)) == nil)
    }

    @Test func expectedPixelsMultipliesSizeByScale() {
        #expect(AppIconChecks.expectedPixels(size: "128x128", scale: "2x") == 256)
        #expect(AppIconChecks.expectedPixels(size: "16x16", scale: "1x") == 16)
        #expect(AppIconChecks.expectedPixels(size: "wide", scale: "1x") == nil)
    }
}

extension String {
    fileprivate func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
