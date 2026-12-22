import CoreGraphics
import Foundation
import OCCore
import OCExport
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
    public static let assetsDirectory = "assets"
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

    /// Absolute URL of a package-relative asset file under `assets/`.
    public func assetURL(name: String) -> URL {
        let filename = URL(fileURLWithPath: name).lastPathComponent
        return
            packageURL
            .appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
            .appendingPathComponent(filename, isDirectory: false)
    }

    /// Loads any referenced custom background image assets from `assets/`.
    public func loadBackgroundAssets() throws -> [String: CGImage] {
        try StudioStore.loadBackgroundAssets(document: document, packageURL: packageURL)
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
            cursor: StudioCursorDecisions(mode: manifest.cursorMode),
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
            duration: info.durationSeconds, frameRate: info.frameRate)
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
    /// with staged atomic replace; the prior manifest and `assets/`
    /// survive until commit succeeds. Unreferenced background images
    /// are garbage-collected on save.
    public static func save(
        document: StudioProjectDocument,
        packageURL: URL,
        appVersion: String,
        pendingAssets: [String: Data] = [:]
    ) throws -> LoadedStudioProject {
        try validateSources(document: document, packageURL: packageURL, pendingAssets: pendingAssets)
        return try write(
            document: document,
            packageURL: packageURL,
            appVersion: appVersion,
            pendingAssets: pendingAssets)
    }

    /// Validates, decodes, and PNG-normalizes a custom background image
    /// for Studio using the shared bounded image loader in `OCExport`.
    public static func loadBackgroundAsset(from url: URL) throws -> GuardedImageLoader.DecodedImageAsset {
        try GuardedImageLoader.loadNormalizedPNG(
            from: url,
            maxEncodedBytes: min(GuardedImageLoader.defaultMaxEncodedBytes, ProjectPackageLayout.maxAssetBytes))
    }

    /// Loads referenced custom background assets from `packageURL/assets/`.
    public static func loadBackgroundAssets(
        document: StudioProjectDocument, packageURL: URL
    ) throws -> [String: CGImage] {
        guard let assetName = referencedBackgroundAsset(in: document) else {
            return [:]
        }
        let url = try validatedAssetURL(for: assetName, packageURL: packageURL)
        let image = try GuardedImageLoader.loadImage(
            from: url,
            maxEncodedBytes: min(GuardedImageLoader.defaultMaxEncodedBytes, ProjectPackageLayout.maxAssetBytes))
        return [assetName: image]
    }

    /// True when `key` has the form `assets/<safe-filename>`.
    public static func isSafeAssetKey(_ key: String) -> Bool {
        let prefix = "\(StudioPackageLayout.assetsDirectory)/"
        guard key.hasPrefix(prefix) else { return false }
        let name = String(key.dropFirst(prefix.count))
        return !name.isEmpty && !name.contains("/") && !name.contains("\\") && name != "." && name != ".."
            && !name.hasPrefix(".")
    }

    public static func referencedBackgroundAsset(in document: StudioProjectDocument) -> String? {
        guard case .customImage(let assetName) = document.background.style?.fill else {
            return nil
        }
        return assetName
    }

    // MARK: - Internals

    static func validateSources(
        document: StudioProjectDocument,
        packageURL: URL,
        pendingAssets: [String: Data] = [:]
    ) throws {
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
        if let assetName = referencedBackgroundAsset(in: document) {
            guard isSafeAssetKey(assetName) else {
                throw OCError(
                    code: .projectCorrupt, details: ["reason": "unsafe-background-asset", "asset": assetName])
            }
            if let data = pendingAssets[assetName] {
                _ = try GuardedImageLoader.decodeImage(
                    from: data,
                    maxEncodedBytes: min(GuardedImageLoader.defaultMaxEncodedBytes, ProjectPackageLayout.maxAssetBytes))
            } else {
                let url = try validatedAssetURL(for: assetName, packageURL: packageURL)
                _ = try GuardedImageLoader.loadImage(
                    from: url,
                    maxEncodedBytes: min(GuardedImageLoader.defaultMaxEncodedBytes, ProjectPackageLayout.maxAssetBytes))
            }
        }
    }

    private static func validatedAssetURL(for assetName: String, packageURL: URL) throws -> URL {
        guard isSafeAssetKey(assetName) else {
            throw OCError(
                code: .projectCorrupt, details: ["reason": "unsafe-background-asset", "asset": assetName])
        }
        let assetsDir = packageURL.appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
        let filename = String(assetName.dropFirst(StudioPackageLayout.assetsDirectory.count + 1))
        let url = assetsDir.appendingPathComponent(filename, isDirectory: false)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OCError(
                code: .projectCorrupt, details: ["reason": "background-asset-missing", "asset": assetName])
        }
        let resolvedPackage = packageURL.resolvingSymlinksInPath().standardized.path
        let resolvedAssets = assetsDir.resolvingSymlinksInPath().standardized.path
        let resolvedFile = url.resolvingSymlinksInPath().standardized.path
        guard resolvedAssets.hasPrefix(resolvedPackage + "/"),
            resolvedFile.hasPrefix(resolvedAssets + "/")
        else {
            throw OCError(
                code: .projectCorrupt, details: ["reason": "asset-escape", "asset": assetName])
        }
        return url
    }

    private static func write(
        document: StudioProjectDocument,
        packageURL: URL,
        appVersion: String = "0.1.0",
        pendingAssets: [String: Data] = [:]
    ) throws -> LoadedStudioProject {
        let manager = FileManager.default
        try manager.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let staging = packageURL.deletingLastPathComponent().appendingPathComponent(
            ".\(packageURL.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)

        let referenced = referencedBackgroundAsset(in: document)
        let stagedAssetsURL = staging.appendingPathComponent(
            StudioPackageLayout.assetsDirectory, isDirectory: true)

        if let assetName = referenced {
            try manager.createDirectory(at: stagedAssetsURL, withIntermediateDirectories: true)
            let filename = String(assetName.dropFirst(StudioPackageLayout.assetsDirectory.count + 1))
            let destination = stagedAssetsURL.appendingPathComponent(filename, isDirectory: false)
            if let data = pendingAssets[assetName] {
                let image = try GuardedImageLoader.decodeImage(
                    from: data,
                    maxEncodedBytes: min(GuardedImageLoader.defaultMaxEncodedBytes, ProjectPackageLayout.maxAssetBytes))
                let pngData = try GuardedImageLoader.normalizeToPNG(image)
                try pngData.write(to: destination, options: .atomic)
            } else {
                let source = try validatedAssetURL(for: assetName, packageURL: packageURL)
                try manager.copyItem(at: source, to: destination)
            }
        }

        let envelope = ProjectEnvelope(
            kind: .studio, appVersion: appVersion, payload: try document.jsonObject())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(envelope)
        let stagedManifestURL = staging.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        try data.write(to: stagedManifestURL, options: .atomic)

        try commitStagedWrite(
            packageURL: packageURL,
            staging: staging,
            stagedAssetsURL: stagedAssetsURL,
            stagedManifestURL: stagedManifestURL,
            hasAssets: referenced != nil)
        return LoadedStudioProject(
            document: document, envelope: envelope, compatibility: .compatible, packageURL: packageURL)
    }

    /// Commits staged `assets/` and `manifest.json`, keeping a temporary
    /// backup of any previous `assets/` directory inside `staging` so a
    /// failed manifest swap restores the prior package state intact.
    static func commitStagedWrite(
        packageURL: URL,
        staging: URL,
        stagedAssetsURL: URL,
        stagedManifestURL: URL,
        hasAssets: Bool,
        swapManifest: (URL, URL) throws -> Void = defaultSwapManifest
    ) throws {
        let manager = FileManager.default
        let existingAssetsURL = packageURL.appendingPathComponent(
            StudioPackageLayout.assetsDirectory, isDirectory: true)
        let manifestURL = packageURL.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        let backupAssetsURL = staging.appendingPathComponent("assets-backup", isDirectory: true)
        var movedExistingAssetsToBackup = false

        if manager.fileExists(atPath: existingAssetsURL.path) {
            try manager.moveItem(at: existingAssetsURL, to: backupAssetsURL)
            movedExistingAssetsToBackup = true
        }
        var installedNewAssets = false
        do {
            if hasAssets {
                try manager.moveItem(at: stagedAssetsURL, to: existingAssetsURL)
                installedNewAssets = true
            }
            try swapManifest(stagedManifestURL, manifestURL)
        } catch {
            if installedNewAssets, manager.fileExists(atPath: existingAssetsURL.path) {
                try? manager.removeItem(at: existingAssetsURL)
            }
            if movedExistingAssetsToBackup, manager.fileExists(atPath: backupAssetsURL.path) {
                try? manager.moveItem(at: backupAssetsURL, to: existingAssetsURL)
            }
            throw error
        }
    }

    private static func defaultSwapManifest(stagedManifestURL: URL, manifestURL: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: manifestURL.path) {
            _ = try manager.replaceItemAt(manifestURL, withItemAt: stagedManifestURL)
        } else {
            try manager.moveItem(at: stagedManifestURL, to: manifestURL)
        }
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
