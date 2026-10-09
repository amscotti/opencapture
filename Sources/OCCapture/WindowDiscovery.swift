import CoreGraphics
import Foundation

/// A shareable display, mapped from ScreenCaptureKit to a Sendable value
/// at the framework boundary.
public struct ShareableDisplay: Sendable, Hashable, Equatable {
    public let displayID: UInt32
    /// Frame in Quartz desktop points (top-left origin).
    public let frameQuartzPoints: CGRect
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(displayID: UInt32, frameQuartzPoints: CGRect, pixelWidth: Int, pixelHeight: Int) {
        self.displayID = displayID
        self.frameQuartzPoints = frameQuartzPoints
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// A shareable window, mapped from ScreenCaptureKit to a Sendable value
/// at the framework boundary. Titles and bundle IDs are metadata for
/// hit-testing and naming; they never enter logs unredacted.
public struct ShareableWindow: Sendable, Hashable, Equatable {
    public let windowID: UInt32
    public let title: String?
    public let appBundleID: String?
    public let appName: String?
    /// Frame in Quartz desktop points (top-left origin).
    public let frameQuartzPoints: CGRect
    public let isOnScreen: Bool
    public let layer: Int

    public init(
        windowID: UInt32, title: String?, appBundleID: String?, appName: String?, frameQuartzPoints: CGRect,
        isOnScreen: Bool, layer: Int
    ) {
        self.windowID = windowID
        self.title = title
        self.appBundleID = appBundleID
        self.appName = appName
        self.frameQuartzPoints = frameQuartzPoints
        self.isOnScreen = isOnScreen
        self.layer = layer
    }
}

public enum WindowDiscovery {
    /// Frontmost on-screen window containing `pointQuartz` (top-left
    /// origin desktop points). The input order must be front-to-back
    /// desktop order; the live gateway guarantees that via `WindowZOrder`,
    /// and the first containing on-screen window wins.
    public static func window(at pointQuartz: CGPoint, in windows: [ShareableWindow]) -> ShareableWindow? {
        windows.first { candidate in
            candidate.isOnScreen && candidate.frameQuartzPoints.contains(pointQuartz)
        }
    }
}
