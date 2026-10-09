import CoreGraphics
import Foundation

/// JSON-stable point.
public struct CodablePoint: Sendable, Hashable, Equatable, Codable {
    // x/y are the JSON and Core Graphics vocabulary; renaming the stored
    // properties would churn the file-format contract for no gain.
    // swiftlint:disable:next identifier_name
    public var x: Double
    // swiftlint:disable:next identifier_name
    public var y: Double

    // swiftlint:disable:next identifier_name
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// JSON-stable rectangle.
public struct CodableRect: Sendable, Hashable, Equatable, Codable {
    // Same JSON vocabulary as CodablePoint above.
    // swiftlint:disable:next identifier_name
    public var x: Double
    // swiftlint:disable:next identifier_name
    public var y: Double
    public var width: Double
    public var height: Double

    // swiftlint:disable:next identifier_name
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(
            x: Double(rect.origin.x), y: Double(rect.origin.y),
            width: Double(rect.size.width), height: Double(rect.size.height))
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }
}
