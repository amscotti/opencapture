import Foundation

/// Hex color value object. All UI chrome colors derive from hex tokens so the
/// palette stays data, not scattered literals.
public enum OCHexColor {
    /// Linear 0...1 channel values with alpha.
    public struct RGBA: Sendable, Equatable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }
    }

    /// Parses `#RGB`, `#RGBA`, `#RRGGBB`, or `#RRGGBBAA` (leading `#` optional).
    /// Returns nil for any other shape, including named colors and CSS functions.
    public static func parse(_ hex: String) -> RGBA? {
        var text = hex
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        let chars = Array(text)
        let expanded: [Character]
        switch chars.count {
        case 3, 4:
            expanded = chars.flatMap { [$0, $0] }
        case 6, 8:
            expanded = chars
        default:
            return nil
        }
        let digits = String(expanded)
        guard let value = UInt32(digits, radix: 16) else {
            return nil
        }
        if expanded.count == 8 {
            return RGBA(
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                alpha: Double(value & 0xFF) / 255
            )
        }
        return RGBA(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
