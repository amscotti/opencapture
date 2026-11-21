import Foundation
import OCCore
import OCRecording

/// Studio package layout: a `.ocproj` directory with kind `studio`.
/// Sources embed under `sources/` so the project is self-contained:
/// moving, renaming, or re-exporting never depends on the original
/// recording bundle or export location, and history/source pruning
/// cannot break a saved project.
///
/// ```
/// <name>.ocproj/
/// ├─ manifest.json        (envelope, kind=studio)
/// ├─ sources/
/// │  ├─ screen.mp4        (bundle screen track, or the flat import)
/// │  ├─ mic.m4a …         (bundle mic segments, when captured)
/// │  ├─ system.m4a        (bundle system track, when captured)
/// │  ├─ camera.mp4        (bundle camera track, when captured)
/// │  ├─ events.json       (bundle journal, when captured)
/// │  └─ appearances/      (bundle cursor assets, when captured)
/// └─ thumbnail.png        (optional poster)
/// ```
public enum StudioPackageLayout {
    public static let sourcesDirectory = "sources"
    public static let appearancesDirectory = "appearances"
    /// Per-source cap: video sources are large, but an unbounded copy
    /// would happily clone a disk-filling file. Bundle screen tracks
    /// over this fail project creation with a clean error.
    public static let maxSourceBytes = 8 * 1_024 * 1_024 * 1_024
}

/// A loaded Studio project: decisions plus resolved package paths.
public struct LoadedStudioProject: Sendable {
    public var document: StudioProjectDocument
    public var envelope: ProjectEnvelope
    public var compatibility: ProjectCompatibility
    public var packageURL: URL

    public init(
        document: StudioProjectDocument,
        envelope: ProjectEnvelope,
        compatibility: ProjectCompatibility,
        packageURL: URL
    ) {
        self.document = document
        self.envelope = envelope
        self.compatibility = compatibility
        self.packageURL = packageURL
    }

    /// Absolute URL of a package-relative source file.
    public func sourceURL(name: String) -> URL {
        packageURL
            .appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
            .appendingPathComponent(name, isDirectory: false)
    }

    /// Loads the embedded journal, or an empty journal for flat
    /// imports. Throws `studioSourceMissing` when a bundle project
    /// names a journal file that is gone.
    public func loadJournal() throws -> EventJournal {
        guard let name = document.source.files.journal else {
            return EventJournal(document: EventJournalDocument(events: []))
        }
        let url = sourceURL(name: name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OCError(code: .studioSourceMissing, details: ["file": name])
        }
        let data = try Data(contentsOf: url)
        let stored = try JSONDecoder().decode(EventJournalDocument.self, from: data)
        return EventJournal(document: stored)
    }
}

public enum StudioStore {
    /// Creates a project from a retained source bundle (`.ocrec`),
    /// copying every track into the package. The full source range is
    /// one initial segment; camera decisions default from the
    /// journal's latest camera event when present.
    public static func createFromBundle(bundleURL: URL, packageURL: URL) async throws
        -> LoadedStudioProject
    {
        let manifest = try SourceBundleReader.loadManifest(bundleURL: bundleURL)
        let journal = try SourceBundleReader.loadJournal(bundleURL: bundleURL)
        let files = try await stageBundle(bundleURL: bundleURL, manifest: manifest, packageURL: packageURL)
        let camera = EventJournal(document: journal).camera(at: manifest.outputDuration)
        let screenDuration =
            manifest.screenStartOutput > 0 && manifest.outputDuration > manifest.screenStartOutput
            ? manifest.outputDuration - manifest.screenStartOutput
            : manifest.outputDuration
        let source = StudioSource(
            kind: .bundle, files: files,
            width: manifest.outputWidth, height: manifest.outputHeight,
            duration: screenDuration, frameRate: Double(manifest.frameRate.rawValue),
            screenStartOutput: manifest.screenStartOutput)
        let document = StudioProjectDocument(
            source: source,
            segments: [StudioSegment(sourceStart: 0, sourceEnd: screenDuration)],
            camera: manifest.hasCameraTrack ? (camera ?? CameraEditDecision()) : nil)
        return try write(document: document, packageURL: packageURL)
    }

    /// Creates a project from one flattened movie file. Trim, manual
    /// zoom, background, and mixed-audio gain work; bundle-only
    /// controls stay disabled with explanations.
    public static func createFromImport(movieURL: URL, packageURL: URL) async throws
        -> LoadedStudioProject
    {
        let info = try await MovieProbe.probe(url: movieURL)
        let staged = try stageImport(movieURL: movieURL, packageURL: packageURL)
        let source = StudioSource(
            kind: .flatImport,
            files: StudioSourceFiles(screen: staged, journal: nil),
            width: info.pixelWidth, height: info.pixelHeight,
            duration: info.durationSeconds, frameRate: 30)
        let document = StudioProjectDocument(
            source: source,
            segments: [StudioSegment(sourceStart: 0, sourceEnd: info.durationSeconds)])
        return try write(document: document, packageURL: packageURL)
    }

    /// True when `url` is a Studio project package. Tolerant:
    /// anything unreadable or of another kind answers false, so the
    /// host can route `.ocproj` URLs by kind before opening.
    public static func isStudioProject(url: URL) -> Bool {
        let manifestURL = url.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        guard
            let data = try? Data(contentsOf: manifestURL),
            let envelope = try? JSONDecoder().decode(ProjectEnvelope.self, from: data)
        else {
            return false
        }
        return envelope.kind == .studio
    }

    /// Opens a stored project: envelope checks, payload decode,
    /// source presence validation. Missing/corrupt/unsupported-major
    /// packages fail cleanly with stable codes.
    public static func open(packageURL: URL) throws -> LoadedStudioProject {
        let manifestURL = packageURL.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw OCError(code: .projectCorrupt, details: ["reason": "missing-manifest"])
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: manifestURL.path)
        let byteCount = (attributes?[.size] as? Int) ?? 0
        guard byteCount <= ProjectPackageLayout.maxManifestBytes else {
            throw OCError(code: .projectCorrupt, details: ["reason": "manifest-too-large"])
        }
        let data = try Data(contentsOf: manifestURL)
        let envelope: ProjectEnvelope
        do {
            envelope = try JSONDecoder().decode(ProjectEnvelope.self, from: data)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "manifest-decode"])
        }
        let compatibility = ProjectCompatibility.negotiate(envelope, supportedKinds: [.studio])
        switch compatibility {
        case .compatible:
            break
        case .newerRequiresReader(let version):
            throw OCError(code: .studioUnsupportedVersion, details: ["version": String(version)])
        case .unsupportedKind(let kind):
            throw OCError(code: .projectCorrupt, details: ["reason": "wrong-kind", "kind": kind])
        }
        let document: StudioProjectDocument
        do {
            document = try StudioProjectDocument.decode(from: envelope.payload)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "payload-decode"])
        }
        if document.version > StudioProjectDocument.currentVersion {
            throw OCError(
                code: .studioUnsupportedVersion, details: ["version": String(document.version)])
        }
        try validateSources(document: document, packageURL: packageURL)
        return LoadedStudioProject(
            document: document, envelope: envelope, compatibility: compatibility, packageURL: packageURL)
    }

    /// Saves decisions (and only decisions — sources are immutable)
    /// with staged atomic replace; the prior manifest survives until
    /// the commit succeeds.
    public static func save(document: StudioProjectDocument, packageURL: URL, appVersion: String) throws
        -> LoadedStudioProject
    {
        try validateSources(document: document, packageURL: packageURL)
        return try write(document: document, packageURL: packageURL, appVersion: appVersion)
    }

    // MARK: - Internals

    static func validateSources(document: StudioProjectDocument, packageURL: URL) throws {
        let sources = packageURL.appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
        let resolvedRoot = sources.resolvingSymlinksInPath().standardized.path
        for name in document.source.files.allNames {
            guard !name.contains("/"), !name.contains("..") else {
                throw OCError(code: .projectCorrupt, details: ["reason": "absolute-source-path"])
            }
            let url = sources.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw OCError(code: .studioSourceMissing, details: ["file": name])
            }
            // Symlink escape check: the resolved file must stay
            // inside the resolved sources directory.
            let resolved = url.resolvingSymlinksInPath().standardized.path
            guard resolved.hasPrefix(resolvedRoot + "/") || resolved == resolvedRoot else {
                throw OCError(code: .projectCorrupt, details: ["reason": "source-escape", "file": name])
            }
        }
        guard !document.source.files.screen.isEmpty else {
            throw OCError(code: .projectCorrupt, details: ["reason": "missing-screen-track"])
        }
    }

    private static func write(
        document: StudioProjectDocument, packageURL: URL, appVersion: String = "0.1.0"
    ) throws -> LoadedStudioProject {
        let manager = FileManager.default
        try manager.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let envelope = ProjectEnvelope(
            kind: .studio, appVersion: appVersion, payload: try document.jsonObject())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(envelope)
        let manifestURL = packageURL.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        let stagedURL = packageURL.appendingPathComponent("manifest.json.staged")
        try data.write(to: stagedURL, options: .atomic)
        if manager.fileExists(atPath: manifestURL.path) {
            _ = try manager.replaceItemAt(manifestURL, withItemAt: stagedURL)
        } else {
            try manager.moveItem(at: stagedURL, to: manifestURL)
        }
        return LoadedStudioProject(
            document: document, envelope: envelope, compatibility: .compatible, packageURL: packageURL)
    }

    private static func stageBundle(bundleURL: URL, manifest: SourceBundleManifest, packageURL: URL) async throws
        -> StudioSourceFiles
    {
        let manager = FileManager.default
        let sources = packageURL.appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
        try manager.createDirectory(at: sources, withIntermediateDirectories: true)
        var files = StudioSourceFiles()
        files.screen = try copyTrack(
            bundleURL: bundleURL, name: SourceBundleLayout.screenTrack, sources: sources, required: true)
        if manifest.hasMicTrack {
            let segmentNames =
                manifest.micSegments.isEmpty
                ? [SourceBundleLayout.micTrack(segment: 0)]
                : manifest.micSegments
            var names: [String] = []
            var starts: [Double] = []
            for (index, segment) in segmentNames.enumerated() {
                let copied = try copyTrack(bundleURL: bundleURL, name: segment, sources: sources, required: false)
                if !copied.isEmpty {
                    names.append(copied)
                    starts.append(index < manifest.micSegmentStarts.count ? manifest.micSegmentStarts[index] : 0)
                }
            }
            files.mic = names
            files.micStarts = starts
        }
        if manifest.hasSystemTrack {
            let copied = try copyTrack(
                bundleURL: bundleURL, name: SourceBundleLayout.systemTrack, sources: sources, required: false)
            files.system = copied.isEmpty ? nil : copied
            files.systemStart = manifest.systemStartOutput
        }
        if manifest.hasCameraTrack {
            let copied = try copyTrack(
                bundleURL: bundleURL, name: SourceBundleLayout.cameraTrack, sources: sources, required: false)
            files.camera = copied.isEmpty ? nil : copied
        }
        let journalName = SourceBundleLayout.journalFilename
        if manager.fileExists(atPath: bundleURL.appendingPathComponent(journalName).path) {
            files.journal = try copyTrack(bundleURL: bundleURL, name: journalName, sources: sources, required: false)
            if files.journal?.isEmpty == true {
                files.journal = nil
            }
        }
        let appearances = bundleURL.appendingPathComponent(
            SourceBundleLayout.appearancesDirectory, isDirectory: true)
        if manager.fileExists(atPath: appearances.path) {
            let destination = sources.appendingPathComponent(
                StudioPackageLayout.appearancesDirectory, isDirectory: true)
            try? manager.removeItem(at: destination)
            try manager.copyItem(at: appearances, to: destination)
        }
        return files
    }

    private static func stageImport(movieURL: URL, packageURL: URL) throws -> String {
        let manager = FileManager.default
        let sources = packageURL.appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
        try manager.createDirectory(at: sources, withIntermediateDirectories: true)
        let ext = movieURL.pathExtension.isEmpty ? "mp4" : movieURL.pathExtension
        let name = "flat." + ext
        try checkSize(url: movieURL, name: name)
        let destination = sources.appendingPathComponent(name)
        try? manager.removeItem(at: destination)
        try manager.copyItem(at: movieURL, to: destination)
        return name
    }

    @discardableResult
    private static func copyTrack(bundleURL: URL, name: String, sources: URL, required: Bool) throws -> String {
        let manager = FileManager.default
        let source = bundleURL.appendingPathComponent(name)
        guard manager.fileExists(atPath: source.path) else {
            if required {
                throw OCError(code: .studioSourceMissing, details: ["file": name])
            }
            return ""
        }
        try checkSize(url: source, name: name)
        let destination = sources.appendingPathComponent(name)
        try? manager.removeItem(at: destination)
        try manager.copyItem(at: source, to: destination)
        return name
    }

    private static func checkSize(url: URL, name: String) throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = (attributes?[.size] as? Int) ?? 0
        if byteCount > StudioPackageLayout.maxSourceBytes {
            throw OCError(code: .historyAssetTooLarge, details: ["file": name])
        }
    }
}
