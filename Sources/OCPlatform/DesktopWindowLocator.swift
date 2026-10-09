import CoreGraphics
import Foundation

/// One row of window-list info, mapped at the framework boundary so
/// the locator stays a pure function over values.
public struct WindowInfo: Sendable, Equatable {
    public var windowNumber: UInt32
    public var ownerName: String
    public var layer: Int32

    public init(windowNumber: UInt32, ownerName: String, layer: Int32) {
        self.windowNumber = windowNumber
        self.ownerName = ownerName
        self.layer = layer
    }
}

public protocol WindowInfoProvider: Sendable {
    func currentWindows() -> [WindowInfo]
}

/// Locates desktop-surface windows (icons, wallpaper) for exclusion
/// from fullscreen captures. Finder draws desktop icons in a window
/// at the desktop level; matching is by owner plus level, never by
/// window title, which is empty and unstable.
///
/// Exclusion is output filtering, not a desktop mutation: it is the
/// only rung of the clutter chain, since desktop-wide hiding has no
/// supported mechanism. IDs that fail to resolve simply exclude
/// nothing; the capture continues with the icons in the shot.
public enum DesktopWindowLocator: Sendable {
    public static func locate(in windows: [WindowInfo]) -> [UInt32] {
        let desktopLevel = CGWindowLevelForKey(.desktopWindow)
        return
            windows
            .filter { $0.ownerName == "Finder" && $0.layer == desktopLevel }
            .map(\.windowNumber)
            .sorted()
    }
}

public struct LiveWindowInfoProvider: WindowInfoProvider {
    public init() {}

    public func currentWindows() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) else {
            return []
        }
        return (list as [AnyObject]).compactMap { entry in
            guard let info = entry as? [String: Any],
                let number = info[kCGWindowNumber as String] as? UInt32,
                let owner = info[kCGWindowOwnerName as String] as? String,
                let layer = info[kCGWindowLayer as String] as? Int32
            else {
                return nil
            }
            return WindowInfo(windowNumber: number, ownerName: owner, layer: layer)
        }
    }
}
