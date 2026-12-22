import Foundation
import OCCore

/// Source-bundle layout (ADR-0009): the editable artifact. Screen
/// media is cursor-free; enabled mic/system/camera media are separate
/// tracks; the versioned journal shares the output timebase. All paths
/// are bundle-relative: bundles move independently of exported files
/// and history pruning.
///
/// ```
/// <name>.ocrec/
/// ├─ manifest.json        (version 1, relative track names only)
/// ├─ screen.mp4           (cursor-free screen)
/// ├─ mic.m4a / mic-N.m4a  (retained mic segments, device channels)
/// ├─ system.m4a           (retained system audio, when enabled)
/// ├─ camera.mp4           (full-frame camera, when enabled)
/// ├─ events.json          (versioned journal)
/// └─ appearances/         (<id>.png cursor assets; empty = stock)
/// ```
public enum SourceBundleLayout {
    public static let bundleExtension = "ocrec"
    public static let manifestFilename = "manifest.json"
    public static let journalFilename = "events.json"
    public static let screenTrack = "screen.mp4"
    public static let systemTrack = "system.m4a"
    public static let cameraTrack = "camera.mp4"
    public static let appearancesDirectory = "appearances"
    public static let inProgressMarker = "in-progress.json"
    public static let manifestVersion = 1

    public static func micTrack(segment: Int) -> String {
        segment == 0 ? "mic.m4a" : "mic-\(segment).m4a"
    }
}

/// Bundle manifest (version 1). Decodes tolerantly; validation
/// rejects absolute paths and missing required tracks.
public struct SourceBundleManifest: Sendable, Equatable, Codable {
    public var version: Int
    public var target: RecordingTarget
    public var preset: RecordingQualityPreset
    public var codec: RecordingVideoCodec
    public var outputWidth: Int
    public var outputHeight: Int
    public var frameRate: RecordingFrameRate
    public var outputDuration: Double
    public var hasMicTrack: Bool
    public var micSegments: [String]
    /// Output-second start of each mic segment (device changes split
    /// segments; export concatenates them on this timeline).
    public var micSegmentStarts: [Double]
    public var hasSystemTrack: Bool
    /// Output-second start of the system track.
    public var systemStartOutput: Double
    /// Output-second start of the screen track (the first video
    /// frame). The screen file itself is normalized to zero, so this
    /// is the anchor that keeps audio and overlays aligned to video.
    public var screenStartOutput: Double
    public var hasCameraTrack: Bool
    public var stockCursor: Bool
    public var cursorMode: RecordingCursorMode
    public var presenterOverlay: PresenterOverlayNote
    public var journalSpilledEvents: Int
    public var droppedVideoFrames: Int
    public var droppedAudioBuffers: Int
    public var droppedCameraFrames: Int
    public var idleVideoFrames: Int
    public var recordedAt: Date

    public init(
        version: Int = SourceBundleLayout.manifestVersion,
        target: RecordingTarget,
        preset: RecordingQualityPreset,
        codec: RecordingVideoCodec,
        outputWidth: Int,
        outputHeight: Int,
        frameRate: RecordingFrameRate,
        outputDuration: Double,
        hasMicTrack: Bool = false,
        micSegments: [String] = [],
        micSegmentStarts: [Double] = [],
        hasSystemTrack: Bool = false,
        systemStartOutput: Double = 0,
        screenStartOutput: Double = 0,
        hasCameraTrack: Bool = false,
        stockCursor: Bool = true,
        cursorMode: RecordingCursorMode = .show,
        presenterOverlay: PresenterOverlayNote = PresenterOverlayNote(),
        journalSpilledEvents: Int = 0,
        droppedVideoFrames: Int = 0,
        droppedAudioBuffers: Int = 0,
        droppedCameraFrames: Int = 0,
        idleVideoFrames: Int = 0,
        recordedAt: Date = Date()
    ) {
        self.version = version
        self.target = target
        self.preset = preset
        self.codec = codec
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.frameRate = frameRate
        self.outputDuration = outputDuration
        self.hasMicTrack = hasMicTrack
        self.micSegments = micSegments
        self.micSegmentStarts = micSegmentStarts
        self.hasSystemTrack = hasSystemTrack
        self.systemStartOutput = systemStartOutput
        self.screenStartOutput = screenStartOutput
        self.hasCameraTrack = hasCameraTrack
        self.stockCursor = stockCursor
        self.cursorMode = cursorMode
        self.presenterOverlay = presenterOverlay
        self.journalSpilledEvents = journalSpilledEvents
        self.droppedVideoFrames = droppedVideoFrames
        self.droppedAudioBuffers = droppedAudioBuffers
        self.droppedCameraFrames = droppedCameraFrames
        self.idleVideoFrames = idleVideoFrames
        self.recordedAt = recordedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? SourceBundleLayout.manifestVersion
        target = try container.decode(RecordingTarget.self, forKey: .target)
        preset = try container.decodeIfPresent(RecordingQualityPreset.self, forKey: .preset) ?? .balanced1080p30
        codec = try container.decodeIfPresent(RecordingVideoCodec.self, forKey: .codec) ?? .h264
        outputWidth = try container.decodeIfPresent(Int.self, forKey: .outputWidth) ?? 0
        outputHeight = try container.decodeIfPresent(Int.self, forKey: .outputHeight) ?? 0
        frameRate = try container.decodeIfPresent(RecordingFrameRate.self, forKey: .frameRate) ?? .fps30
        outputDuration = try container.decodeIfPresent(Double.self, forKey: .outputDuration) ?? 0
        hasMicTrack = try container.decodeIfPresent(Bool.self, forKey: .hasMicTrack) ?? false
        micSegments = try container.decodeIfPresent([String].self, forKey: .micSegments) ?? []
        micSegmentStarts =
            try container.decodeIfPresent([Double].self, forKey: .micSegmentStarts) ?? []
        hasSystemTrack = try container.decodeIfPresent(Bool.self, forKey: .hasSystemTrack) ?? false
        systemStartOutput =
            try container.decodeIfPresent(Double.self, forKey: .systemStartOutput) ?? 0
        screenStartOutput =
            try container.decodeIfPresent(Double.self, forKey: .screenStartOutput) ?? 0
        hasCameraTrack = try container.decodeIfPresent(Bool.self, forKey: .hasCameraTrack) ?? false
        stockCursor = try container.decodeIfPresent(Bool.self, forKey: .stockCursor) ?? true
        cursorMode =
            try container.decodeIfPresent(RecordingCursorMode.self, forKey: .cursorMode) ?? .show
        presenterOverlay =
            try container.decodeIfPresent(PresenterOverlayNote.self, forKey: .presenterOverlay)
            ?? PresenterOverlayNote()
        journalSpilledEvents =
            try container.decodeIfPresent(Int.self, forKey: .journalSpilledEvents) ?? 0
        droppedVideoFrames =
            try container.decodeIfPresent(Int.self, forKey: .droppedVideoFrames) ?? 0
        droppedAudioBuffers =
            try container.decodeIfPresent(Int.self, forKey: .droppedAudioBuffers) ?? 0
        droppedCameraFrames =
            try container.decodeIfPresent(Int.self, forKey: .droppedCameraFrames) ?? 0
        idleVideoFrames = try container.decodeIfPresent(Int.self, forKey: .idleVideoFrames) ?? 0
        recordedAt = try container.decodeIfPresent(Date.self, forKey: .recordedAt) ?? Date()
    }
}

/// Reads and validates source bundles: manifest + journal parsing,
/// track presence, and the independence rule (no absolute paths).
public enum SourceBundleReader {
    /// Loads and validates the manifest. Throws `projectCorrupt`
    /// when the bundle is unreadable or references absolute paths.
    public static func loadManifest(bundleURL: URL) throws -> SourceBundleManifest {
        let url = bundleURL.appendingPathComponent(SourceBundleLayout.manifestFilename)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["missing": "manifest"])
        }
        let manifest: SourceBundleManifest
        do {
            manifest = try JSONDecoder().decode(SourceBundleManifest.self, from: data)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "manifest-decode"])
        }
        guard manifest.version <= SourceBundleLayout.manifestVersion else {
            throw OCError(
                code: .projectUnsupportedVersion,
                details: ["version": String(manifest.version)])
        }
        for segment in manifest.micSegments where segment.hasPrefix("/") || segment.contains("..") {
            throw OCError(code: .projectCorrupt, details: ["reason": "absolute-track-path"])
        }
        return manifest
    }

    /// Loads the journal document (empty when absent: a bundle with no
    /// observed events is valid).
    public static func loadJournal(bundleURL: URL) throws -> EventJournalDocument {
        let url = bundleURL.appendingPathComponent(SourceBundleLayout.journalFilename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return EventJournalDocument()
        }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(EventJournalDocument.self, from: data)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "journal-decode"])
        }
    }

    /// Required track URLs for one manifest. Missing files are
    /// reported, not fabricated: the caller decides recoverability.
    public static func trackStatus(bundleURL: URL, manifest: SourceBundleManifest)
        -> [(name: String, exists: Bool)]
    {
        var names = [SourceBundleLayout.screenTrack]
        if manifest.hasMicTrack {
            names += manifest.micSegments.isEmpty ? [SourceBundleLayout.micTrack(segment: 0)] : manifest.micSegments
        }
        if manifest.hasSystemTrack {
            names.append(SourceBundleLayout.systemTrack)
        }
        if manifest.hasCameraTrack {
            names.append(SourceBundleLayout.cameraTrack)
        }
        return names.map { name in
            let exists = FileManager.default.fileExists(
                atPath: bundleURL.appendingPathComponent(name).path)
            return (name, exists)
        }
    }
}
