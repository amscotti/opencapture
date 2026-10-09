import CoreGraphics

/// Byte offsets for an eight-bit, four-channel bitmap pixel. Alpha order
/// describes the word; byte order describes memory (CAP-15/BGT-02).
public struct BitmapByteLayout: Sendable, Equatable {
    public let red: Int
    public let green: Int
    public let blue: Int
    public let alpha: Int?

    public static func rgba32(alphaInfo: CGImageAlphaInfo, bitmapInfo: CGBitmapInfo) -> BitmapByteLayout? {
        let first: Bool
        let hasAlpha: Bool
        switch alphaInfo {
        case .premultipliedFirst, .first:
            first = true
            hasAlpha = true
        case .premultipliedLast, .last:
            first = false
            hasAlpha = true
        case .noneSkipFirst:
            first = true
            hasAlpha = false
        case .noneSkipLast:
            first = false
            hasAlpha = false
        default:
            return nil
        }
        let little = bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little
        func offset(_ index: Int) -> Int { little ? 3 - index : index }
        return BitmapByteLayout(
            red: offset(first ? 1 : 0), green: offset(first ? 2 : 1), blue: offset(first ? 3 : 2),
            alpha: hasAlpha ? offset(first ? 0 : 3) : nil)
    }
}
