import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCPlatform
import OCRecording
import OCSettings
import OCUIOverlay
import OCUIRecording

/// Pure builders from recording setup to engine inputs: target
/// resolution, stream requests, output geometry, engine config,
/// permission/device mapping, and capability probing.
enum RecordingRunBuilder {
    /// Resolves an overlay confirmation to an engine target plus the
    /// setup choice shown to the user.
    static func resolveTarget(
        _ result: SelectionResult, snapshots: [DisplaySnapshot]
    ) -> (target: RecordingTarget, choice: RecordingTargetChoice)? {
        switch result {
        case .area(let rect):
            guard let display = displayContaining(rect.center, snapshots: snapshots) else {
                return nil
            }
            return (
                .area(rectAppKit: rect, displayID: display.displayID),
                .area
            )
        case .window(let window):
            return (
                .window(windowID: window.windowID),
                .window(windowID: window.windowID, title: window.title)
            )
        case .display(let displayID):
            let index = snapshots.firstIndex { $0.displayID == displayID } ?? 0
            return (
                .display(displayID: displayID),
                .display(index: index, name: displayName(index: index, snapshots: snapshots))
            )
        }
    }

    /// Resolves a setup choice back to an engine target at Start.
    static func target(
        for choice: RecordingTargetChoice, area: CGRect?, snapshots: [DisplaySnapshot]
    ) -> RecordingTarget? {
        switch choice {
        case .area:
            guard let area, let display = displayContaining(area.center, snapshots: snapshots) else {
                return nil
            }
            return .area(rectAppKit: area, displayID: display.displayID)
        case .window(let windowID, _):
            guard let windowID else {
                return nil
            }
            return .window(windowID: windowID)
        case .display(let index, _):
            guard snapshots.indices.contains(index) else {
                return nil
            }
            return .display(displayID: snapshots[index].displayID)
        }
    }

    static func displayContaining(_ point: CGPoint, snapshots: [DisplaySnapshot]) -> DisplaySnapshot? {
        snapshots.first { $0.frame.contains(point) } ?? snapshots.first { $0.isMain } ?? snapshots.first
    }

    static func displayName(index: Int, snapshots: [DisplaySnapshot]) -> String {
        guard snapshots.indices.contains(index) else {
            return "Display \(index + 1)"
        }
        return snapshots[index].isMain ? "Display \(index + 1) (Main)" : "Display \(index + 1)"
    }

    static func displayNames(snapshots: [DisplaySnapshot]) -> [String] {
        snapshots.indices.map { displayName(index: $0, snapshots: snapshots) }
    }

    /// Builds the engine configuration from setup plus the resolved
    /// target. GIF flavor drops audio sources (GIFs are silent);
    /// retention follows `RetentionPolicy`.
    /// Source-retention policy: retained bundles need BOTH the
    /// retain-editable-sources preference and non-off history retention
    /// so a bundle can never orphan without its history entry.
    struct RetentionPolicy: Sendable {
        let history: HistoryRetention
        let editableSources: Bool

        var retainSources: Bool {
            editableSources && history != .off
        }
    }

    static func config(
        selection: RecordingSetupSelection,
        target: RecordingTarget,
        retention: RetentionPolicy,
        retinaDownscale: Bool,
        excludingWindowIDs: [UInt32]
    ) -> RecordingConfig {
        let silent = selection.gifFlavor
        return RecordingConfig(
            target: target,
            preset: selection.preset,
            codec: selection.codec,
            retinaDownscale: retinaDownscale,
            excludingWindowIDs: excludingWindowIDs,
            mic: selection.micEnabled && !silent
                ? MicSourceConfig(deviceUID: selection.micUID, mono: selection.micMono) : nil,
            systemAudio: selection.systemAudioEnabled && !silent,
            camera: selection.cameraEnabled ? CameraSourceConfig(deviceUID: selection.cameraUID) : nil,
            cursor: selection.cursorMode,
            clicks: selection.clickEnabled ? selection.clickStyle : nil,
            keys: selection.keyDisplayEnabled
                ? KeyCaptureConfig(mode: selection.keyDisplayMode, theme: selection.keyDisplayTheme) : nil,
            flavor: silent ? .gif : .mp4,
            gifSlider: selection.gifQuality,
            retainSources: retention.retainSources)
    }

    /// Builds the ScreenCaptureKit request for a target. Area rects
    /// convert to display-local Quartz points; windows size from
    /// their confirmed frame (the stream scales to fit on resize).
    static func streamRequest(
        target: RecordingTarget,
        preset: RecordingQualityPreset,
        retinaDownscale: Bool = false,
        windowFrameQuartz: CGRect?,
        environment: StreamRequestEnvironment
    ) -> ScreenStreamRequest? {
        switch target {
        case .area(let rect, let displayID):
            return areaStreamRequest(
                rect: rect, displayID: displayID, preset: preset,
                retinaDownscale: retinaDownscale, environment: environment)
        case .window(let windowID):
            return windowStreamRequest(
                windowID: windowID, preset: preset, retinaDownscale: retinaDownscale,
                windowFrameQuartz: windowFrameQuartz, environment: environment)
        case .display(let displayID):
            return displayStreamRequest(
                displayID: displayID, preset: preset, retinaDownscale: retinaDownscale,
                environment: environment)
        }
    }

    private static func areaStreamRequest(
        rect: CGRect, displayID: UInt32, preset: RecordingQualityPreset,
        retinaDownscale: Bool, environment: StreamRequestEnvironment
    ) -> ScreenStreamRequest? {
        guard let display = environment.snapshots.first(where: { $0.displayID == displayID }) else {
            return nil
        }
        let quartz = OCGeometry.appKitToQuartz(rect, mainHeightPoints: environment.mainHeightPoints)
        let displayOrigin = displayQuartzOrigin(display.frame, mainHeightPoints: environment.mainHeightPoints)
        let local = quartz.offsetBy(dx: -displayOrigin.x, dy: -displayOrigin.y)
        let scale = display.scale
        let sized = OutputSizer.outputSize(
            sourceWidth: max(Int((rect.width * scale).rounded()), 16),
            sourceHeight: max(Int((rect.height * scale).rounded()), 16),
            preset: preset, retinaDownscale: retinaDownscale)
        return ScreenStreamRequest(
            displayID: displayID, sourceRectPoints: local,
            pixelWidth: sized.width, pixelHeight: sized.height,
            frameRate: preset.frameRate, capturesAudio: environment.capturesAudio,
            excludingWindowIDs: environment.excludingWindowIDs)
    }

    private static func windowStreamRequest(
        windowID: UInt32, preset: RecordingQualityPreset, retinaDownscale: Bool,
        windowFrameQuartz: CGRect?, environment: StreamRequestEnvironment
    ) -> ScreenStreamRequest? {
        guard let frame = windowFrameQuartz else {
            return nil
        }
        let center = CGPoint(x: frame.midX, y: environment.mainHeightPoints - frame.midY)
        let scale = displayContaining(center, snapshots: environment.snapshots)?.scale ?? 2
        let sized = OutputSizer.outputSize(
            sourceWidth: max(Int((frame.width * scale).rounded()), 16),
            sourceHeight: max(Int((frame.height * scale).rounded()), 16),
            preset: preset, retinaDownscale: retinaDownscale)
        return ScreenStreamRequest(
            windowID: windowID, pixelWidth: sized.width, pixelHeight: sized.height,
            frameRate: preset.frameRate, capturesAudio: environment.capturesAudio)
    }

    private static func displayStreamRequest(
        displayID: UInt32, preset: RecordingQualityPreset,
        retinaDownscale: Bool, environment: StreamRequestEnvironment
    ) -> ScreenStreamRequest? {
        guard let display = environment.snapshots.first(where: { $0.displayID == displayID }) else {
            return nil
        }
        let scale = display.scale
        let sized = OutputSizer.outputSize(
            sourceWidth: max(Int((display.frame.width * scale).rounded()), 16),
            sourceHeight: max(Int((display.frame.height * scale).rounded()), 16),
            preset: preset, retinaDownscale: retinaDownscale)
        return ScreenStreamRequest(
            displayID: displayID, pixelWidth: sized.width, pixelHeight: sized.height,
            frameRate: preset.frameRate, capturesAudio: environment.capturesAudio,
            excludingWindowIDs: environment.excludingWindowIDs)
    }

    /// Builds output geometry for event mapping: desktop origin in
    /// top-left points plus pixels per point. Window sources report
    /// unknown size until the first frame.
    static func geometry(
        target: RecordingTarget,
        windowFrameQuartz: CGRect?,
        snapshots: [DisplaySnapshot],
        mainHeightPoints: CGFloat
    ) -> OutputGeometry {
        switch target {
        case .area(let rect, let displayID):
            let display = snapshots.first { $0.displayID == displayID }
            let scale = display?.scale ?? 1
            let quartz = OCGeometry.appKitToQuartz(rect, mainHeightPoints: mainHeightPoints)
            return OutputGeometry(
                sourceWidth: Int((rect.width * scale).rounded()),
                sourceHeight: Int((rect.height * scale).rounded()),
                desktopOriginX: quartz.minX,
                desktopOriginY: quartz.minY,
                pixelsPerPoint: scale)
        case .window:
            guard let frame = windowFrameQuartz else {
                return OutputGeometry()
            }
            let center = CGPoint(x: frame.midX, y: mainHeightPoints - frame.midY)
            let scale = displayContaining(center, snapshots: snapshots)?.scale ?? 1
            return OutputGeometry(
                desktopOriginX: frame.minX,
                desktopOriginY: frame.minY,
                pixelsPerPoint: scale)
        case .display(let displayID):
            guard let display = snapshots.first(where: { $0.displayID == displayID }) else {
                return OutputGeometry()
            }
            let origin = displayQuartzOrigin(display.frame, mainHeightPoints: mainHeightPoints)
            let scale = display.scale
            return OutputGeometry(
                sourceWidth: Int((display.frame.width * scale).rounded()),
                sourceHeight: Int((display.frame.height * scale).rounded()),
                desktopOriginX: origin.x,
                desktopOriginY: origin.y,
                pixelsPerPoint: scale)
        }
    }

    static func displayQuartzOrigin(_ appKitFrame: CGRect, mainHeightPoints: CGFloat) -> CGPoint {
        CGPoint(x: appKitFrame.minX, y: mainHeightPoints - appKitFrame.maxY)
    }

}

/// Display/permission inputs for stream requests, bundled so the
/// request builder stays within the parameter-count rule.
struct StreamRequestEnvironment {
    var snapshots: [DisplaySnapshot]
    var mainHeightPoints: CGFloat
    var capturesAudio: Bool
    var excludingWindowIDs: [UInt32]
}

/// Permission/device mapping and capability probing for setup.
extension RecordingRunBuilder {
    /// Maps a live permission snapshot into setup states.
    static func permissions(_ snapshot: PermissionSnapshot) -> RecordingPermissions {
        RecordingPermissions(
            screen: mapStatus(snapshot.status(.screenRecording)),
            microphone: mapStatus(snapshot.status(.microphone)),
            camera: mapStatus(snapshot.status(.camera)),
            inputMonitoring: mapStatus(snapshot.status(.inputMonitoring)))
    }

    static func mapStatus(_ status: PermissionStatus) -> RecordingPermissionState {
        switch status {
        case .granted: return .granted
        case .denied, .unavailable: return .denied
        case .requestNeeded, .unknown: return .notDetermined
        }
    }

    static func deviceOptions(_ devices: [MediaDevice]) -> [RecordingDeviceOption] {
        devices.map {
            RecordingDeviceOption(uid: $0.uniqueID, displayName: $0.name, isSystemDefault: $0.isDefault)
        }
    }

    /// Probes the chosen preset/codec with real probe encodes and
    /// reports fallbacks. Nominal 16:9 sizes validate the encoder
    /// path; the writer re-validates exact sizes at start.
    static func capability(preset: RecordingQualityPreset, codec: RecordingVideoCodec) async -> RecordingSetupCapability
    {
        let nominal: (width: Int, height: Int) =
            switch preset {
            case .balanced1080p30: (1920, 1080)
            case .smooth1080p60: (1920, 1080)
            case .crisp4k30: (3840, 2160)
            }
        let chosen = await VideoCapability.validate(
            width: nominal.width, height: nominal.height,
            frameRate: preset.frameRate, codec: codec)
        var fallbackPreset: RecordingQualityPreset?
        if !chosen.supported {
            // Fall back along the preset ladder with the same codec.
            // Without a fallback the probe verdict still shows (the
            // writer re-validates exact sizes at start).
            for candidate: RecordingQualityPreset in [.balanced1080p30, .smooth1080p60] {
                let verdict = await VideoCapability.validate(
                    width: 1920, height: 1080,
                    frameRate: candidate.frameRate, codec: codec)
                if verdict.supported {
                    fallbackPreset = candidate
                    break
                }
            }
        }
        var fallbackCodec: RecordingVideoCodec?
        var codecSupported = true
        if codec == .hevc {
            let hevc = await VideoCapability.validate(
                width: nominal.width, height: nominal.height,
                frameRate: preset.frameRate, codec: .hevc)
            if !hevc.supported {
                let h264 = await VideoCapability.validate(
                    width: nominal.width, height: nominal.height,
                    frameRate: preset.frameRate, codec: .h264)
                codecSupported = false
                fallbackCodec = h264.supported ? .h264 : nil
            }
        }
        return RecordingSetupCapability(
            presetSupported: chosen.supported,
            fallbackPreset: fallbackPreset,
            codecSupported: codecSupported,
            fallbackCodec: fallbackCodec)
    }

}

extension CGRect {
    fileprivate var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
