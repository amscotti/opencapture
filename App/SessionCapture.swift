import AppKit
import CoreGraphics
import Foundation
import OCBackground
import OCCapture
import OCCore
import OCPlatform
import OCSettings
import OCUIOverlay

/// Per-session capture execution: frozen grabs, shareable windows, and
/// area/window/display capture with window framing. Owned by the
/// session controller; one coordinator serves one live session.
@MainActor
final class CaptureCoordinator {
    struct Output {
        let kind: CaptureKind
        let image: CGImage
        let scale: OCScale
        let window: ShareableWindow?
    }

    struct Inputs {
        let options: CaptureOptions
        let framing: WindowFramingPrefs
        let cropNotch: Bool
        let freezeEnabled: Bool
        let excludingWindowIDs: [UInt32]
    }

    private let capture: CaptureService
    private let cursor = CursorProvider()
    private let frozen = FrozenFrameStore()

    private(set) var snapshots: [DisplaySnapshot] = []
    private(set) var mainHeight: CGFloat = 0
    private(set) var quartzFrames: [OCDisplayFrame] = []

    init(capture: CaptureService) {
        self.capture = capture
    }

    func begin(snapshots: [DisplaySnapshot], mainHeight: CGFloat) {
        self.snapshots = snapshots
        self.mainHeight = mainHeight
        quartzFrames = snapshots.map { $0.quartzFrame(mainHeightPoints: mainHeight) }
    }

    func reset() async {
        snapshots = []
        quartzFrames = []
        await clearFrozen()
    }

    func clearFrozen() async {
        await frozen.removeAll()
    }

    func freeze(excluding: [UInt32]) async throws {
        await frozen.removeAll()
        for frame in quartzFrames {
            let source = try await capture.grabDisplayRaw(display: frame, excludingWindowIDs: excluding)
            await frozen.store(
                FrozenFrame(
                    key: .display(displayID: frame.displayID),
                    image: source.image,
                    capturedAt: source.capturedAt,
                    coveragePoints: source.coveragePoints,
                    scale: source.scale))
        }
    }

    func frozenImage(for displayID: UInt32) async -> CGImage? {
        await frozen.frame(for: .display(displayID: displayID))?.image
    }

    func fetchWindows() async throws -> [ShareableWindow] {
        try await capture.shareableContent().windows
    }

    func cursorStamp() -> CursorStamp? {
        cursor.currentStamp(mainHeightPoints: mainHeight)
    }

    /// Live region grab for scrolling frames and text capture:
    /// always screenshots now, never the frozen store.
    func grabAreaLive(
        rectAppKit: CGRect, options: CaptureOptions, excludingWindowIDs: [UInt32]
    ) async throws -> CaptureResult {
        let quartz = OCGeometry.appKitToQuartz(rectAppKit, mainHeightPoints: mainHeight)
        guard let selection = OCGeometry.classifySelection(quartz, displays: quartzFrames) else {
            throw OCError(code: .invalidSelection)
        }
        let request = AreaCaptureRequest(
            selection: selection, displays: quartzFrames,
            excludingWindowIDs: excludingWindowIDs, options: options)
        return try await capture.captureArea(request)
    }

    func execute(result: SelectionResult, inputs: Inputs) async throws -> Output {
        switch result {
        case .area(let rectAppKit):
            return try await executeArea(rectAppKit: rectAppKit, inputs: inputs)
        case .window(let window):
            return try await executeWindow(window: window, inputs: inputs)
        case .display(let displayID):
            return try await executeDisplay(displayID: displayID, inputs: inputs)
        }
    }

    private func executeArea(rectAppKit: CGRect, inputs: Inputs) async throws -> Output {
        let quartz = OCGeometry.appKitToQuartz(rectAppKit, mainHeightPoints: mainHeight)
        guard let selection = OCGeometry.classifySelection(quartz, displays: quartzFrames) else {
            throw OCError(code: .invalidSelection)
        }
        if inputs.freezeEnabled {
            let sources = try await frozenSources(for: selection)
            let result = try await capture.frozenArea(sources: sources, selection: selection, options: inputs.options)
            return Output(kind: .area, image: result.image, scale: result.scale, window: nil)
        }
        let request = AreaCaptureRequest(
            selection: selection, displays: quartzFrames,
            excludingWindowIDs: inputs.excludingWindowIDs, options: inputs.options)
        let result = try await capture.captureArea(request)
        return Output(kind: .area, image: result.image, scale: result.scale, window: nil)
    }

    private func frozenSources(for selection: SpanningSelection) async throws -> [CapturedSource] {
        var sources: [CapturedSource] = []
        for displayID in selection.displayIDs {
            guard let frame = await frozen.frame(for: .display(displayID: displayID)) else {
                throw OCError(code: .captureTargetGone, details: ["display": String(displayID)])
            }
            sources.append(
                CapturedSource(
                    origin: .display(displayID: displayID), image: frame.image,
                    capturedAt: frame.capturedAt, coveragePoints: frame.coveragePoints, scale: frame.scale))
        }
        return sources
    }

    private func executeWindow(window: ShareableWindow, inputs: Inputs) async throws -> Output {
        // Window capture is live-only: the target is unknown until the
        // click, so no stored window image exists (declared freeze
        // combination; never labeled frozen).
        let fresh = try await capture.shareableContent()
        guard let live = fresh.windows.first(where: { $0.windowID == window.windowID }) else {
            throw OCError(code: .captureTargetGone, details: ["window": String(window.windowID)])
        }
        let scale = Self.displayScale(for: live.frameQuartzPoints, in: quartzFrames)
        let request = WindowCaptureRequest(windowID: live.windowID, scale: scale, options: inputs.options)
        let result = try await capture.captureWindow(request, window: live)
        let framed =
            WindowFramingApplier.apply(
                image: result.image, prefs: inputs.framing, scale: result.scale.pixelsPerPoint) ?? result.image
        return Output(kind: .window, image: framed, scale: result.scale, window: live)
    }

    private static func displayScale(for windowFrame: CGRect, in displays: [OCDisplayFrame]) -> OCScale {
        let best =
            displays
            .map { display -> (area: CGFloat, scale: OCScale) in
                let overlap = display.framePoints.intersection(windowFrame)
                let area = overlap.isNull ? 0 : overlap.width * overlap.height
                return (area, display.scale)
            }
            .filter { $0.area > 0 }
            .max { $0.area < $1.area }
        return best?.scale ?? OCScale(pixelsPerPoint: 1)
    }

    private func executeDisplay(displayID: UInt32, inputs: Inputs) async throws -> Output {
        guard let frame = quartzFrames.first(where: { $0.displayID == displayID }) else {
            throw OCError(code: .captureTargetGone, details: ["display": String(displayID)])
        }
        if inputs.freezeEnabled, let stored = await frozen.frame(for: .display(displayID: displayID)) {
            return try await frozenDisplayOutput(frame: frame, stored: stored, inputs: inputs)
        }
        let request = DisplayCaptureRequest(
            display: frame, excludingWindowIDs: inputs.excludingWindowIDs,
            notchStripPoints: notchStrip(for: displayID), cropNotch: inputs.cropNotch, options: inputs.options)
        let result = try await capture.captureDisplay(request)
        return Output(kind: .display, image: result.image, scale: result.scale, window: nil)
    }

    private func frozenDisplayOutput(frame: OCDisplayFrame, stored: FrozenFrame, inputs: Inputs) async throws -> Output
    {
        let source = CapturedSource(
            origin: .display(displayID: frame.displayID), image: stored.image,
            capturedAt: stored.capturedAt, coveragePoints: stored.coveragePoints, scale: stored.scale)
        let result = try await capture.frozenDisplay(
            source: source, options: inputs.options,
            notchStripPoints: inputs.cropNotch ? notchStrip(for: frame.displayID) : 0)
        return Output(kind: .display, image: result.image, scale: result.scale, window: nil)
    }

    private func notchStrip(for displayID: UInt32) -> CGFloat {
        snapshots.first { $0.displayID == displayID }?.safeAreaTopPoints ?? 0
    }
}

/// Bakes the window framing preferences (shadow, background,
/// padding) into the captured pixels. Unresolvable backgrounds fall
/// back to transparent rather than failing the capture.
enum WindowFramingApplier {
    static func apply(image: CGImage, prefs: WindowFramingPrefs, scale: Double = 1) -> CGImage? {
        let fill: BackgroundFill
        switch prefs.background {
        case .transparent:
            fill = .none
        case .color(let red, let green, let blue):
            fill = .color(red: red, green: green, blue: blue, alpha: 1)
        case .wallpaper:
            fill = wallpaperFill() ?? .none
        case .customImage(let path):
            fill = imageFill(url: URL(fileURLWithPath: path)) ?? .none
        }
        let factor = CGFloat(max(scale, 1))
        let framing = WindowFraming(
            includeShadow: prefs.includeShadow,
            style: FramingStyle(
                padding: prefs.padding * factor,
                background: fill,
                contentCornerRadius: 12 * factor,
                shadowRadius: 40 * factor,
                shadowOpacity: 0.35,
                shadowOffsetY: 12 * factor))
        return FramingRenderer.compose(base: image, style: framing.effectiveStyle)
    }

    private static func wallpaperFill() -> BackgroundFill? {
        guard let screen = NSScreen.main,
            let url = NSWorkspace.shared.desktopImageURL(for: screen)
        else {
            return nil
        }
        return imageFill(url: url)
    }

    private static func imageFill(url: URL) -> BackgroundFill? {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return nil
        }
        return .image(image)
    }
}
