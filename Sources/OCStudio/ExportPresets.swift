import Foundation
import OCCore

/// Export presets with fixed documented dimensions, crop/fit rules,
/// and codec/audio/profile expectations. Validated locally by
/// encoding (never by uploading anywhere).
public struct StudioExportPreset: Sendable, Hashable, Equatable, Codable, Identifiable {
    public var id: String
    public var displayName: String
    public var width: Int
    public var height: Int
    public var fit: StudioExportFit
    public var codec: RecordingVideoCodec
    public var frameRate: RecordingFrameRate
    public var includeAudio: Bool

    public init(
        id: String,
        displayName: String,
        width: Int,
        height: Int,
        fit: StudioExportFit,
        codec: RecordingVideoCodec = .h264,
        frameRate: RecordingFrameRate = .fps30,
        includeAudio: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.width = width
        self.height = height
        self.fit = fit
        self.codec = codec
        self.frameRate = frameRate
        self.includeAudio = includeAudio
    }

    /// Landscape 16:9 for YouTube/desktop.
    public static let landscape = StudioExportPreset(
        id: "landscape-1080p", displayName: "Landscape 1080p",
        width: 1920, height: 1080, fit: .fit(padding: .black))
    /// Square 1:1 for feeds.
    public static let square = StudioExportPreset(
        id: "square-1080", displayName: "Square 1080",
        width: 1080, height: 1080, fit: .fit(padding: .black))
    /// Vertical 9:16 for stories/shorts.
    public static let vertical = StudioExportPreset(
        id: "vertical-1080x1920", displayName: "Vertical 1080×1920",
        width: 1080, height: 1920, fit: .fit(padding: .black))
    /// Source size passthrough (no canvas change).
    public static let sourceSize = StudioExportPreset(
        id: "source-size", displayName: "Source size",
        width: 0, height: 0, fit: .none)

    public static let builtins: [StudioExportPreset] = [.landscape, .square, .vertical, .sourceSize]

    public static func builtin(id: String) -> StudioExportPreset? {
        builtins.first { $0.id == id }
    }
}

/// How the rendered frame maps onto the preset canvas.
public enum StudioExportFit: Sendable, Hashable, Equatable, Codable {
    /// No canvas change (source-size preset).
    case none
    /// Scale to fit inside the canvas, padding the remainder.
    case fit(padding: StudioPadding)
    /// Scale to fill the canvas, center-cropping the overflow.
    case fill
}

/// Padding color for fit mode.
public enum StudioPadding: String, Sendable, Hashable, Equatable, Codable {
    case black
}

public enum StudioExportSizing {
    /// Output canvas size for `preset` over a source frame. The
    /// source-size preset returns the normalized source size.
    public static func canvasSize(preset: StudioExportPreset, sourceWidth: Int, sourceHeight: Int) -> (Int, Int) {
        switch preset.fit {
        case .none:
            return (sourceWidth, sourceHeight)
        case .fit, .fill:
            return (preset.width, preset.height)
        }
    }

    /// Draw rect of the source frame inside the canvas (top-left
    /// origin, pixels). Fit letterboxes; fill center-crops.
    public static func drawRect(
        preset: StudioExportPreset, sourceWidth: Double, sourceHeight: Double, canvasWidth: Double,
        canvasHeight: Double
    ) -> CGRect {
        switch preset.fit {
        case .none:
            return CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        case .fit:
            let scale = min(canvasWidth / sourceWidth, canvasHeight / sourceHeight)
            let width = sourceWidth * scale
            let height = sourceHeight * scale
            return CGRect(x: (canvasWidth - width) / 2, y: (canvasHeight - height) / 2, width: width, height: height)
        case .fill:
            let scale = max(canvasWidth / sourceWidth, canvasHeight / sourceHeight)
            let width = sourceWidth * scale
            let height = sourceHeight * scale
            return CGRect(x: (canvasWidth - width) / 2, y: (canvasHeight - height) / 2, width: width, height: height)
        }
    }
}
