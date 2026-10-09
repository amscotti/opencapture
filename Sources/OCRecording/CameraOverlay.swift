import Foundation
import OCCore

/// Camera edit decision (REC-06): position, size, shape, mirror, and
/// fullscreen as data — never a destructive change to the retained
/// camera track. The rect is normalized 0–1 over the output frame
/// (top-left origin), so decisions survive re-exports at any size.
public struct CameraEditDecision: Sendable, Hashable, Equatable, Codable {
    public var shape: CameraBubbleShape
    public var rect: NormalizedRect
    public var mirrored: Bool
    public var fullscreen: Bool
    /// False hides the bubble without touching the retained track.
    public var visible: Bool

    public init(
        shape: CameraBubbleShape = .circle,
        rect: NormalizedRect = NormalizedRect(x: 0.72, y: 0.68, width: 0.22, height: 0.22),
        mirrored: Bool = true,
        fullscreen: Bool = false,
        visible: Bool = true
    ) {
        self.shape = shape
        self.rect = rect
        self.mirrored = mirrored
        self.fullscreen = fullscreen
        self.visible = visible
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CameraEditDecision()
        shape = try container.decodeIfPresent(CameraBubbleShape.self, forKey: .shape) ?? defaults.shape
        rect = try container.decodeIfPresent(NormalizedRect.self, forKey: .rect) ?? defaults.rect
        mirrored = try container.decodeIfPresent(Bool.self, forKey: .mirrored) ?? defaults.mirrored
        fullscreen = try container.decodeIfPresent(Bool.self, forKey: .fullscreen) ?? defaults.fullscreen
        visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? defaults.visible
    }
}

/// Normalized rect (0–1, top-left origin) shared by camera decisions.
public struct NormalizedRect: Sendable, Hashable, Equatable, Codable {
    // x/y are the journal and Core Graphics vocabulary; renaming the
    // stored properties would churn the persisted contract for no gain.
    public var x: Double  // swiftlint:disable:this identifier_name
    public var y: Double  // swiftlint:disable:this identifier_name
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {  // swiftlint:disable:this identifier_name
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        x = try container.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try container.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(Double.self, forKey: .height) ?? 0
    }

    /// Denormalizes to output pixels, clamped inside the frame.
    public func denormalize(frameWidth: Double, frameHeight: Double) -> CGRect {
        let rect = CGRect(
            x: x * frameWidth, y: y * frameHeight,
            width: width * frameWidth, height: height * frameHeight)
        return rect.intersection(CGRect(x: 0, y: 0, width: frameWidth, height: frameHeight))
    }
}

/// Presenter Overlay observation (REC-06): macOS draws its own
/// presenter overlay outside our process when the user enables it in
/// system settings. There is no API to enable, disable, or reliably
/// detect it, so the bundle records only what the user tells us (a
/// confirmation in the recording setup) and the export never
/// double-composites a camera bubble over baked-in overlay pixels.
public struct PresenterOverlayNote: Sendable, Hashable, Equatable, Codable {
    /// The user confirmed the OS overlay was active during capture.
    public var userConfirmedActive: Bool
    /// Free-text description of already-baked effects that cannot be
    /// re-edited (for example "OS reaction thumbs-up at 00:41").
    public var bakedEffects: [String]

    public init(userConfirmedActive: Bool = false, bakedEffects: [String] = []) {
        self.userConfirmedActive = userConfirmedActive
        self.bakedEffects = bakedEffects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userConfirmedActive =
            try container.decodeIfPresent(Bool.self, forKey: .userConfirmedActive) ?? false
        bakedEffects = try container.decodeIfPresent([String].self, forKey: .bakedEffects) ?? []
    }
}
