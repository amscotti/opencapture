import CoreGraphics
import Foundation
import OCCore

/// Options shared by every capture path.
public struct CaptureOptions: Sendable, Equatable {
    public var cursor: CursorCapture
    public var cursorStamp: CursorStamp?
    public var retina: RetinaMode
    public var color: ColorExportPolicy
    /// Abbreviated suffix decision lives in export; the engine only
    /// needs the downscale policy, which `retina` carries.

    public init(
        cursor: CursorCapture = .exclude, cursorStamp: CursorStamp? = nil, retina: RetinaMode = .native,
        color: ColorExportPolicy = .preserve
    ) {
        self.cursor = cursor
        self.cursorStamp = cursorStamp
        self.retina = retina
        self.color = color
    }
}

/// Area capture over classified display snapshots.
public struct AreaCaptureRequest: Sendable, Equatable {
    public let selection: SpanningSelection
    /// Snapshots in Quartz desktop points for every display the
    /// selection may touch (immutable for the session).
    public let displays: [OCDisplayFrame]
    /// Our own overlay window IDs to exclude from display captures.
    public let excludingWindowIDs: [UInt32]
    public let options: CaptureOptions

    public init(
        selection: SpanningSelection, displays: [OCDisplayFrame], excludingWindowIDs: [UInt32], options: CaptureOptions
    ) {
        self.selection = selection
        self.displays = displays
        self.excludingWindowIDs = excludingWindowIDs
        self.options = options
    }
}

/// Full-display capture of one display.
public struct DisplayCaptureRequest: Sendable, Equatable {
    public let display: OCDisplayFrame
    public let excludingWindowIDs: [UInt32]
    /// Documented top safe-area strip in points (zero when the display
    /// has no notch/safe area). Cropped only when `cropNotch` is set.
    public let notchStripPoints: CGFloat
    public let cropNotch: Bool
    public let options: CaptureOptions

    public init(
        display: OCDisplayFrame, excludingWindowIDs: [UInt32], notchStripPoints: CGFloat, cropNotch: Bool,
        options: CaptureOptions
    ) {
        self.display = display
        self.excludingWindowIDs = excludingWindowIDs
        self.notchStripPoints = notchStripPoints
        self.cropNotch = cropNotch
        self.options = options
    }
}

/// Desktop-independent window capture.
public struct WindowCaptureRequest: Sendable, Equatable {
    public let windowID: UInt32
    /// Backing scale of the display under the window, for explicit
    /// output sizing.
    public let scale: OCScale
    public let options: CaptureOptions

    public init(windowID: UInt32, scale: OCScale, options: CaptureOptions) {
        self.windowID = windowID
        self.scale = scale
        self.options = options
    }
}
