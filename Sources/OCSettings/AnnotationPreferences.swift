import Foundation
import OCCore

/// Editor tool identity (ANN tools + transforms). Stable strings: the
/// default-tool preference and presets reference tools by these IDs.
public enum EditorToolID: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case select
    case arrow
    case line
    case rectangle
    case filledRectangle
    case ellipse
    case pencil
    case highlighter
    case text
    case counter
    case spotlight
    case pixelate
    case blur
    case opaqueFill
    case crop
}

/// Serializable palette color (sRGB 0…1). The annotation engine
/// converts these to working-space colors at use time.
public struct StoredColor: Sendable, Hashable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// The factory palette: eight colors covering annotation needs.
    public static let factoryPalette: [StoredColor] = [
        StoredColor(red: 0.95, green: 0.20, blue: 0.20),
        StoredColor(red: 0.18, green: 0.42, blue: 1.0),
        StoredColor(red: 0.20, green: 0.70, blue: 0.30),
        StoredColor(red: 1.0, green: 0.62, blue: 0.10),
        StoredColor(red: 1.0, green: 0.85, blue: 0.20),
        StoredColor(red: 0.62, green: 0.30, blue: 0.90),
        StoredColor(red: 0, green: 0, blue: 0),
        StoredColor(red: 1, green: 1, blue: 1),
    ]
}
