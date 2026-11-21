import Foundation

/// What a Studio project edits: a full retained source bundle (every
/// control available) or one flattened import (only the edits its
/// tracks permit). All file names are package-relative; a project
/// never depends on the original recording or export location.
public struct StudioSource: Sendable, Hashable, Equatable, Codable {
    public var kind: StudioSourceKind
    public var files: StudioSourceFiles
    /// Source frame size in pixels (screen track for bundles).
    public var width: Int
    public var height: Int
    /// Source timeline length in output seconds.
    public var duration: Double
    public var frameRate: Double
    /// Recording output time of screen frame 0 for bundle sources
    /// (`screen.mp4` starts at 0 while the journal and audio use
    /// recording output seconds).
    public var screenStartOutput: Double

    public init(
        kind: StudioSourceKind,
        files: StudioSourceFiles,
        width: Int = 0,
        height: Int = 0,
        duration: Double = 0,
        frameRate: Double = 30,
        screenStartOutput: Double = 0
    ) {
        self.kind = kind
        self.files = files
        self.width = width
        self.height = height
        self.duration = duration
        self.frameRate = frameRate
        self.screenStartOutput = screenStartOutput
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(StudioSourceKind.self, forKey: .kind) ?? .flatImport
        files = try container.decodeIfPresent(StudioSourceFiles.self, forKey: .files) ?? StudioSourceFiles()
        width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
        duration = try container.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        frameRate = try container.decodeIfPresent(Double.self, forKey: .frameRate) ?? 30
        screenStartOutput = try container.decodeIfPresent(Double.self, forKey: .screenStartOutput) ?? 0
    }
}

public enum StudioSourceKind: String, Sendable, Hashable, Equatable, Codable {
    /// Embedded retained bundle: screen + separate audio/camera +
    /// event journal. Every Studio control is available.
    case bundle
    /// One flattened movie (possibly with a mixed audio track).
    /// Trim, manual zoom, background, and mixed-audio gain work;
    /// cursor/camera/separate-audio controls stay disabled.
    case flatImport
}

/// Package-relative source file names (all inside `sources/`).
public struct StudioSourceFiles: Sendable, Hashable, Equatable, Codable {
    /// Screen track for bundles, the movie for flat imports.
    public var screen: String
    public var mic: [String]
    /// Source-second start of each mic segment (device changes split
    /// segments; the mix concatenates them on this timeline).
    public var micStarts: [Double]
    public var system: String?
    /// Source-second start of the system track.
    public var systemStart: Double
    public var camera: String?
    public var journal: String?

    public init(
        screen: String = "",
        mic: [String] = [],
        micStarts: [Double] = [],
        system: String? = nil,
        systemStart: Double = 0,
        camera: String? = nil,
        journal: String? = nil
    ) {
        self.screen = screen
        self.mic = mic
        self.micStarts = micStarts
        self.system = system
        self.systemStart = systemStart
        self.camera = camera
        self.journal = journal
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        screen = try container.decodeIfPresent(String.self, forKey: .screen) ?? ""
        mic = try container.decodeIfPresent([String].self, forKey: .mic) ?? []
        micStarts = try container.decodeIfPresent([Double].self, forKey: .micStarts) ?? []
        system = try container.decodeIfPresent(String.self, forKey: .system)
        systemStart = try container.decodeIfPresent(Double.self, forKey: .systemStart) ?? 0
        camera = try container.decodeIfPresent(String.self, forKey: .camera)
        journal = try container.decodeIfPresent(String.self, forKey: .journal)
    }

    /// Every referenced file name for presence validation.
    public var allNames: [String] {
        var names = [screen] + mic
        if let system {
            names.append(system)
        }
        if let camera {
            names.append(camera)
        }
        if let journal {
            names.append(journal)
        }
        return names.filter { !$0.isEmpty }
    }
}

/// Per-control availability for one project. The UI disables
/// unavailable controls and shows the reason; nothing claims to
/// recover a source that was never captured.
public struct StudioCapabilities: Sendable, Equatable {
    public var hasJournal: Bool
    public var hasCamera: Bool
    public var hasMic: Bool
    public var hasSystemAudio: Bool
    public var hasMixedAudio: Bool

    public init(
        hasJournal: Bool = false,
        hasCamera: Bool = false,
        hasMic: Bool = false,
        hasSystemAudio: Bool = false,
        hasMixedAudio: Bool = false
    ) {
        self.hasJournal = hasJournal
        self.hasCamera = hasCamera
        self.hasMic = hasMic
        self.hasSystemAudio = hasSystemAudio
        self.hasMixedAudio = hasMixedAudio
    }

    /// Availability derived from the embedded file set plus the
    /// measured track facts (`mixedAudio` is true when a flat import
    /// carries an audio track).
    public static func resolve(files: StudioSourceFiles, kind: StudioSourceKind, mixedAudio: Bool) -> StudioCapabilities
    {
        switch kind {
        case .bundle:
            return StudioCapabilities(
                hasJournal: files.journal != nil,
                hasCamera: files.camera != nil,
                hasMic: !files.mic.isEmpty,
                hasSystemAudio: files.system != nil,
                hasMixedAudio: false)
        case .flatImport:
            return StudioCapabilities(hasMixedAudio: mixedAudio)
        }
    }

    public var cursorControls: ControlAvailability {
        hasJournal ? .available : .unavailable(reason: ControlReasons.needsBundleJournal)
    }

    public var smoothingControls: ControlAvailability {
        cursorControls
    }

    public var clickControls: ControlAvailability {
        hasJournal ? .available : .unavailable(reason: ControlReasons.needsBundleJournal)
    }

    public var keyControls: ControlAvailability {
        hasJournal ? .available : .unavailable(reason: ControlReasons.needsBundleJournal)
    }

    public var cameraControls: ControlAvailability {
        if hasCamera {
            return .available
        }
        return .unavailable(reason: ControlReasons.noCameraTrack)
    }

    public var smartZoomControls: ControlAvailability {
        hasJournal ? .available : .unavailable(reason: ControlReasons.smartZoomNeedsJournal)
    }

    public var micControls: ControlAvailability {
        hasMic ? .available : .unavailable(reason: ControlReasons.noMicTrack)
    }

    public var systemControls: ControlAvailability {
        hasSystemAudio ? .available : .unavailable(reason: ControlReasons.noSystemTrack)
    }

    public var mixedAudioControls: ControlAvailability {
        if hasMic || hasSystemAudio || hasMixedAudio {
            return .available
        }
        return .unavailable(reason: ControlReasons.noAudioTrack)
    }
}

/// One control's availability plus the UI-facing explanation.
public enum ControlAvailability: Sendable, Equatable {
    case available
    case unavailable(reason: String)
}

/// Stable explanation strings for disabled Studio controls. Asserted
/// by tests; user-facing copy lives in the UI strings catalog and
/// must stay in sync with these reasons.
public enum ControlReasons {
    public static let needsBundleJournal =
        "Needs a recording bundle with cursor metadata. This flattened import has none."
    public static let noCameraTrack =
        "No separate camera track was captured. Camera edits need a bundle with camera enabled."
    public static let smartZoomNeedsJournal =
        "Smart zoom follows recorded cursor activity. Manual zoom still works on this import."
    public static let noMicTrack = "No microphone track was captured for this recording."
    public static let noSystemTrack = "No system-audio track was captured for this recording."
    public static let noAudioTrack = "This project has no audio track."
}
