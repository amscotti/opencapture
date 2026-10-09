import Foundation

/// Image export format (IO-01). WebP exists as a stable case but is
/// honestly unavailable until the encoder decision resolves; the UI
/// never offers it and the encoder refuses it with `encoderUnavailable`.
public enum ExportImageFormat: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case png
    case jpeg
    case heic
    case webP

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .webP: return "webp"
        }
    }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .webP: return "WebP"
        }
    }

    /// Formats the settings UI may offer today.
    public static var availableFormats: [ExportImageFormat] {
        [.png, .jpeg, .heic]
    }

    /// Matches a save-panel extension to an encodable format, so Save
    /// As encodes what the user chose rather than the stale default.
    /// Returns nil for unknown or unavailable extensions.
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png":
            self = .png
        case "jpg", "jpeg":
            self = .jpeg
        case "heic":
            self = .heic
        default:
            return nil
        }
    }

    /// True when this build can encode the format.
    public var encoderAvailable: Bool {
        self != .webP
    }

    /// Resolves a capture-preset format override. Returns nil for
    /// unknown or unencodable raw values so the caller falls back to
    /// the configured format; a bad preset never breaks delivery.
    public init?(capturePresetFormat rawValue: String) {
        guard let format = ExportImageFormat(rawValue: rawValue), format.encoderAvailable else {
            return nil
        }
        self = format
    }

    public var preservesTransparency: Bool {
        switch self {
        case .png, .heic, .webP: return true
        case .jpeg: return false
        }
    }
}

/// Screenshot resolution preference (CAP-14).
public enum ScreenshotRetinaMode: String, Sendable, Hashable, Equatable, Codable {
    case native
    case scaled1x
}

/// Screenshot color preference (CAP-15).
public enum ScreenshotColorPolicy: String, Sendable, Hashable, Equatable, Codable {
    case preserve
    case convertToSRGB
}

/// Quick Access Overlay corner (QAO-08 v1).
public enum QAOCorner: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// Quick Access card size: the panel width per card.
public enum QAOCardSize: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case compact
    case regular
    case large

    /// Panel width in points for this size.
    public var panelWidth: Double {
        switch self {
        case .compact: return 300
        case .regular: return 340
        case .large: return 400
        }
    }
}

/// Window-capture background choice (CAP-03 basic).
public enum WindowBackgroundChoice: Sendable, Hashable, Equatable, Codable {
    case transparent
    case color(red: Double, green: Double, blue: Double)
    case wallpaper
    case customImage(path: String)
}

/// Window-capture framing preferences. Framing bakes into the output
/// pixels at capture time; only these preferences persist, not a
/// separate retained source layer.
public struct WindowFramingPrefs: Sendable, Hashable, Equatable, Codable {
    public var includeShadow: Bool
    public var background: WindowBackgroundChoice
    public var padding: Double

    public init(includeShadow: Bool = true, background: WindowBackgroundChoice = .transparent, padding: Double = 48) {
        self.includeShadow = includeShadow
        self.background = background
        self.padding = padding
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        includeShadow = try container.decodeIfPresent(Bool.self, forKey: .includeShadow) ?? true
        background = try container.decodeIfPresent(WindowBackgroundChoice.self, forKey: .background) ?? .transparent
        padding = try container.decodeIfPresent(Double.self, forKey: .padding) ?? 48
    }
}
