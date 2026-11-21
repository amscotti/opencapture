import Foundation
import OCCore

/// Lightweight metadata-only GIF header and block-delay parser: measures
/// canvas dimensions, byte size, and cumulative frame delay without
/// decompressing every bitmap frame into memory.
enum GIFStreamMetadata {
    struct Metrics {
        let width: Int
        let height: Int
        let duration: Double
        let byteCount: Int
    }

    static func probe(url: URL) throws -> Metrics {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count >= 14 else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-header"])
        }
        let header = String(decoding: data[0..<6], as: Unicode.ASCII.self)
        guard header == "GIF87a" || header == "GIF89a" else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-signature"])
        }
        let width = Int(UInt16(data[6]) | (UInt16(data[7]) << 8))
        let height = Int(UInt16(data[8]) | (UInt16(data[9]) << 8))
        var cursor = 13 + colorTableBytes(packed: data[10])
        let (frameCount, duration) = try scanBlocks(data: data, cursor: &cursor)
        guard frameCount > 0, width > 0, height > 0 else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-empty"])
        }
        return Metrics(width: width, height: height, duration: duration, byteCount: data.count)
    }

    private static func scanBlocks(data: Data, cursor: inout Int) throws -> (Int, Double) {
        var frameCount = 0
        var totalDuration = 0.0
        var pendingDelay: Double?
        while cursor < data.count {
            let block = data[cursor]
            cursor += 1
            if block == 0x3B {
                break
            } else if block == 0x21 {
                guard cursor < data.count else { break }
                let label = data[cursor]
                cursor += 1
                pendingDelay = parseExtension(label: label, data: data, cursor: &cursor) ?? pendingDelay
            } else if block == 0x2C {
                try skipImageBlock(in: data, cursor: &cursor)
                frameCount += 1
                totalDuration += pendingDelay ?? 0.1
                pendingDelay = nil
            } else {
                throw OCError(code: .encodeFailed, details: ["stage": "gif-block"])
            }
        }
        return (frameCount, totalDuration)
    }

    private static func skipImageBlock(in data: Data, cursor: inout Int) throws {
        guard cursor + 9 <= data.count else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-image"])
        }
        let lctBytes = colorTableBytes(packed: data[cursor + 8])
        cursor += 9 + lctBytes
        guard cursor < data.count else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-lzw"])
        }
        cursor += 1
        skipSubBlocks(in: data, cursor: &cursor)
    }

    private static func colorTableBytes(packed: UInt8) -> Int {
        guard (packed & 0x80) != 0 else {
            return 0
        }
        return 3 * (1 << (Int(packed & 0x07) + 1))
    }

    private static func parseExtension(label: UInt8, data: Data, cursor: inout Int) -> Double? {
        var delay: Double?
        if label == 0xF9, cursor + 4 <= data.count, data[cursor] == 4 {
            let centiseconds = UInt16(data[cursor + 2]) | (UInt16(data[cursor + 3]) << 8)
            delay = centiseconds > 0 ? max(Double(centiseconds) / 100.0, 0.02) : 0.1
        }
        skipSubBlocks(in: data, cursor: &cursor)
        return delay
    }

    private static func skipSubBlocks(in data: Data, cursor: inout Int) {
        while cursor < data.count {
            let size = Int(data[cursor])
            cursor += 1
            if size == 0 {
                return
            }
            cursor = min(cursor + size, data.count)
        }
    }
}
