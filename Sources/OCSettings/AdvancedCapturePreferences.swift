import Foundation

/// Scrolling capture direction (CAP-04). Vertical scrolls page-like
/// content downward; horizontal scrolls wide content sideways.
public enum ScrollDirection: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case vertical
    case horizontal
}

/// Scrolling capture mode (CAP-04). Manual asks the user to scroll
/// between frame grabs and needs no extra grant; automatic posts
/// scroll events and requires Accessibility trust.
public enum ScrollCaptureMode: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case manual
    case automatic
}

/// All-In-One entry mode (WF-03): which overlay mode the All-In-One
/// command opens. Recording opens the overlay with record intent.
public enum AIODefaultMode: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case area
    case window
    case display
    case scroll
    case text
    case record
}

/// One remembered capture area (CAP-05/CAP-06): the last confirmed
/// region in AppKit desktop points plus the display it lived on. A
/// stored area is valid only while its display is present with an
/// unchanged frame; anything else invalidates it instead of
/// remapping it to another display.
public struct StoredArea: Sendable, Hashable, Equatable, Codable {
    public var rectAppKit: CGRect
    public var displayID: UInt32
    public var displayFrame: CGRect

    public init(rectAppKit: CGRect, displayID: UInt32, displayFrame: CGRect) {
        self.rectAppKit = rectAppKit
        self.displayID = displayID
        self.displayFrame = displayFrame
    }

    /// True when `displays` still contains this exact display frame.
    /// CGRect is Codable as an array of numbers; equality is exact.
    public func isValid(now displays: [(id: UInt32, frame: CGRect)]) -> Bool {
        displays.contains { $0.id == displayID && $0.frame == displayFrame }
    }
}
