import CoreGraphics
import Foundation
import OCCore
import ScreenCaptureKit

/// Sendable shareable-content snapshot, mapped at the framework boundary.
public struct ShareableContentSnapshot: Sendable, Equatable {
    public let displays: [ShareableDisplay]
    public let windows: [ShareableWindow]

    public init(displays: [ShareableDisplay], windows: [ShareableWindow]) {
        self.displays = displays
        self.windows = windows
    }
}

/// Injectable ScreenCaptureKit seam. The live gateway refetches
/// shareable content inside every capture call so filters always use
/// fresh framework objects; tests inject deterministic fakes.
public protocol SCKGateway: Sendable {
    func shareableContent() async throws -> ShareableContentSnapshot
    func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage
    func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage
}

/// Maps ScreenCaptureKit failures to stable errors. The permission
/// signature (`-3801`) is pinned by the recording-spike probes; task
/// cancellation stays distinguishable from failure.
public enum SCKErrorMapper {
    public static let permissionDeniedCode = -3801

    public static func map(_ error: Error) -> OCError {
        if error is CancellationError {
            return OCError(code: .captureCancelled)
        }
        let nsError = error as NSError
        if nsError.code == permissionDeniedCode {
            return OCError(
                code: .capturePermissionDenied, recovery: .openSettings, details: ["code": String(nsError.code)])
        }
        return OCError(
            code: .captureFailed,
            recovery: .retry,
            details: ["domain": nsError.domain, "code": String(nsError.code)])
    }
}

public struct LiveSCKGateway: SCKGateway {
    public init() {}

    public func shareableContent() async throws -> ShareableContentSnapshot {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let windows = WindowZOrder.frontToBack(
                windows: content.windows.map(Self.mapWindow),
                desktopOrder: Self.cgFrontToBackWindowIDs())
            return ShareableContentSnapshot(
                displays: content.displays.map(Self.mapDisplay),
                windows: windows)
        } catch {
            throw SCKErrorMapper.map(error)
        }
    }

    /// Front-to-back on-screen window IDs from the Compositing window
    /// list — the only source that guarantees z-order (`SCShareableContent`
    /// window arrays carry none).
    private static func cgFrontToBackWindowIDs() -> [UInt32] {
        guard
            let list = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else {
            return []
        }
        return list.compactMap { info in
            (info[kCGWindowNumber as String] as? Int).map { UInt32($0) }
        }
    }

    public func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let live = content.displays.first(where: { $0.displayID == display.displayID }) else {
                throw OCError(code: .captureTargetGone, details: ["display": String(display.displayID)])
            }
            let excluded = newExcludingSet(from: content.windows, ids: excludingWindowIDs)
            let filter = SCContentFilter(display: live, excludingWindows: excluded)
            let configuration = Self.displayConfiguration(
                pixelWidth: display.pixelWidth, pixelHeight: display.pixelHeight)
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw SCKErrorMapper.map(error)
        }
    }

    public func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let live = content.windows.first(where: { $0.windowID == window.windowID }) else {
                throw OCError(code: .captureTargetGone, details: ["window": String(window.windowID)])
            }
            let filter = SCContentFilter(desktopIndependentWindow: live)
            let configuration = Self.windowConfiguration(pixelSize: pixelSize)
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw SCKErrorMapper.map(error)
        }
    }

    // MARK: - Private

    private func newExcludingSet(from windows: [SCWindow], ids: [UInt32]) -> [SCWindow] {
        let wanted = Set(ids)
        return windows.filter { wanted.contains($0.windowID) }
    }

    private static func mapDisplay(_ display: SCDisplay) -> ShareableDisplay {
        let pixels = Self.displayPixelDimensions(
            displayID: display.displayID, pointWidth: display.width, pointHeight: display.height)
        return ShareableDisplay(
            displayID: display.displayID,
            frameQuartzPoints: display.frame,
            pixelWidth: pixels.width,
            pixelHeight: pixels.height)
    }

    /// True physical pixels for a display. `SCDisplay.width/height` are
    /// points while `SCStreamConfiguration.width/height` are pixels.
    /// The current display mode's pixel dimensions are the reliable
    /// source (`CGDisplayPixelsWide` misleadingly reports the logical
    /// size on current macOS); points are only a defensive fallback
    /// when the display is no longer registered.
    static func displayPixelDimensions(displayID: UInt32, pointWidth: Int, pointHeight: Int) -> (
        width: Int, height: Int
    ) {
        if let mode = CGDisplayCopyDisplayMode(displayID), mode.pixelWidth > 0, mode.pixelHeight > 0 {
            return (mode.pixelWidth, mode.pixelHeight)
        }
        return (pointWidth, pointHeight)
    }

    private static func mapWindow(_ window: SCWindow) -> ShareableWindow {
        ShareableWindow(
            windowID: window.windowID,
            title: window.title,
            appBundleID: window.owningApplication?.bundleIdentifier,
            appName: window.owningApplication?.applicationName,
            frameQuartzPoints: window.frame,
            isOnScreen: window.isOnScreen,
            layer: window.windowLayer)
    }

    /// Display configuration: native size and profile, opaque, no
    /// SCK-drawn cursor (the pipeline composites its own stamp).
    static func displayConfiguration(pixelWidth: Int, pixelHeight: Int) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = pixelWidth
        configuration.height = pixelHeight
        configuration.captureResolution = .best
        configuration.shouldBeOpaque = true
        configuration.showsCursor = false
        return configuration
    }

    /// Window configuration: explicit pixel size, transparent, no SCK-drawn
    /// cursor. SCK's own shadow framing is disabled — the pipeline composes
    /// its own padding and shadow — and content is scaled to fit the
    /// requested size so mixed-DPI windows never letterbox.
    static func windowConfiguration(pixelSize: CGSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixelSize.width.rounded(.up))
        configuration.height = Int(pixelSize.height.rounded(.up))
        configuration.captureResolution = .best
        configuration.shouldBeOpaque = false
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.scalesToFit = true
        return configuration
    }
}
