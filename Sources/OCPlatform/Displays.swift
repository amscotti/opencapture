import AppKit
import Foundation
import OCCore

/// Immutable snapshot of one display's geometry, captured once per session.
///
/// Snapshots are values: a session holds them for its lifetime instead of
/// re-querying live screens, so hotplug during a capture cannot silently
/// remap coordinates to a different display.
public struct DisplaySnapshot: Sendable, Equatable {
    public let displayID: UInt32
    /// Frame in desktop points (AppKit coordinates).
    public let frame: CGRect
    /// Usable presentation area, excluding the menu bar and Dock. Capture
    /// math continues to use the full frame; floating UI uses this area.
    public let visibleFrame: CGRect
    /// Physical pixels per logical point.
    public let scale: Double
    public let isMain: Bool
    /// Documented top safe-area inset in points (notch strip; zero when
    /// the display reports none). Read from the live screen once per
    /// session — never inferred from pixels.
    public let safeAreaTopPoints: CGFloat

    public init(
        displayID: UInt32, frame: CGRect, scale: Double, isMain: Bool,
        safeAreaTopPoints: CGFloat = 0, visibleFrame: CGRect? = nil
    ) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.scale = scale
        self.isMain = isMain
        self.safeAreaTopPoints = safeAreaTopPoints
    }

    /// Snapshot as a geometry-layer frame for capture math.
    public var geometryFrame: OCDisplayFrame {
        OCDisplayFrame(displayID: displayID, framePoints: frame, scale: OCScale(pixelsPerPoint: scale))
    }

    /// Capture-ready frame: Quartz desktop coordinates (top-left
    /// origin). `mainHeightPoints` is the main display's height, taken
    /// from the same snapshot set.
    public func quartzFrame(mainHeightPoints: CGFloat) -> OCDisplayFrame {
        OCDisplayFrame(
            displayID: displayID,
            framePoints: OCGeometry.appKitToQuartz(frame, mainHeightPoints: mainHeightPoints),
            scale: OCScale(pixelsPerPoint: scale))
    }
}

/// Injectable seam for display discovery. Engines depend on this protocol,
/// never on `NSScreen` directly, so geometry logic is testable headless.
public protocol DisplayProvider: Sendable {
    func currentSnapshots() -> [DisplaySnapshot]
}

/// Live `NSScreen`-backed display provider.
public struct NSScreenDisplayProvider: DisplayProvider {
    struct RawScreen: Sendable {
        var displayID: UInt32?
        var frame: CGRect
        var visibleFrame: CGRect
        var scale: CGFloat
        var safeAreaTopPoints: CGFloat
    }

    public init() {}

    public func currentSnapshots() -> [DisplaySnapshot] {
        let screens = NSScreen.screens.map { screen in
            RawScreen(
                displayID: Self.screenNumber(screen),
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                scale: screen.backingScaleFactor,
                safeAreaTopPoints: screen.safeAreaInsets.top
            )
        }
        return Self.makeSnapshots(from: screens)
    }

    static func makeSnapshots(from screens: [RawScreen]) -> [DisplaySnapshot] {
        // Global AppKit↔Quartz conversion is anchored to the primary
        // desktop origin, not the screen currently holding keyboard focus.
        let mainNumber = screens.first?.displayID
        return screens.map { screen in
            let number = screen.displayID ?? 0
            return DisplaySnapshot(
                displayID: number,
                frame: screen.frame,
                scale: screen.scale,
                isMain: number == mainNumber,
                safeAreaTopPoints: screen.safeAreaTopPoints,
                visibleFrame: screen.visibleFrame
            )
        }
    }

    private static func screenNumber(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
