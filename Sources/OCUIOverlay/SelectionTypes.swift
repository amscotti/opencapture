import AppKit
import Foundation
import OCCapture
import OCCore
import OCPlatform

/// Confirmed selection from the overlay, in desktop coordinates.
public enum SelectionResult: Sendable, Equatable {
    /// Area in AppKit desktop points.
    case area(rectAppKit: CGRect)
    case window(ShareableWindow)
    case display(displayID: UInt32)
}

/// Overlay capture mode (toolbar chips). The record chip opens
/// recording setup; the overlay itself never records.
public enum OverlayMode: Sendable, Hashable, Equatable {
    case area
    case window
    case display
    case scroll
    case text
    case record

    /// Digit-key shortcut shown on the toolbar chip.
    public var shortcutDigit: String {
        switch self {
        case .area: return "1"
        case .window: return "2"
        case .display: return "3"
        case .scroll: return "4"
        case .text: return "5"
        case .record: return "6"
        }
    }

    /// Carbon key codes for the digit shortcuts (1–6 above QWERTY).
    public static func shortcut(keyCode: UInt16) -> OverlayMode? {
        switch keyCode {
        case 18: return .area
        case 19: return .window
        case 20: return .display
        case 21: return .scroll
        case 23: return .text
        case 22: return .record
        default: return nil
        }
    }
}

public enum SelectionPhase: Sendable, Hashable, Equatable {
    case idle
    case dragging
    case refine
}

public enum SnapEdge: Sendable, Hashable, Equatable {
    case minX
    case maxX
    case minYEdge
    case maxYEdge
}

@MainActor
extension SelectionModel {
    // MARK: - Coordinate conversion

    /// SwiftUI-local point (top-left origin) to AppKit desktop points.
    public func localToDesktop(_ local: CGPoint, in display: DisplaySnapshot) -> CGPoint {
        CGPoint(x: display.frame.minX + local.x, y: display.frame.maxY - local.y)
    }

    /// AppKit desktop rect to SwiftUI-local rect (top-left origin).
    public func desktopToLocal(_ rect: CGRect, in display: DisplaySnapshot) -> CGRect {
        CGRect(
            x: rect.minX - display.frame.minX,
            y: display.frame.maxY - rect.maxY,
            width: rect.width, height: rect.height)
    }

    /// AppKit desktop point to Quartz desktop points (for window
    /// hit-testing against shareable frames).
    public func desktopToQuartz(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: mainHeightPoints - point.y)
    }

    public func display(containing point: CGPoint) -> DisplaySnapshot? {
        displays.first { $0.frame.contains(point) }
    }
}
