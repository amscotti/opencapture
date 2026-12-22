import CoreGraphics
import Foundation
import OCCore

/// Annotation payload inside the `.ocproj` envelope. Unknown top-level
/// keys survive a compatible resave byte-identically.
public struct AnnotationPayload: Sendable, Equatable, Codable {
    public var baseAsset: String
    public var objects: [AnnotationObject]
    public var canvas: CanvasState
    public var background: BackgroundState
    public var nextCounterNumber: Int
    public var unknownFields: JSONObject

    public init(
        baseAsset: String = "assets/base.png",
        objects: [AnnotationObject] = [],
        canvas: CanvasState,
        background: BackgroundState = .none,
        nextCounterNumber: Int = 1,
        unknownFields: JSONObject = [:]
    ) {
        self.baseAsset = baseAsset
        self.objects = objects
        self.canvas = canvas
        self.background = background
        self.nextCounterNumber = nextCounterNumber
        self.unknownFields = unknownFields
    }

    private enum CodingKeys: String, CodingKey {
        case baseAsset
        case objects
        case canvas
        case background
        case nextCounterNumber
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseAsset = try container.decode(String.self, forKey: .baseAsset)
        objects = try container.decode([AnnotationObject].self, forKey: .objects)
        canvas = try container.decode(CanvasState.self, forKey: .canvas)
        background = try container.decodeIfPresent(BackgroundState.self, forKey: .background) ?? .none
        nextCounterNumber = try container.decodeIfPresent(Int.self, forKey: .nextCounterNumber) ?? 1
        // Preserve every unrecognized top-level key for resave.
        let all = try decoder.singleValueContainer().decode([String: JSONValue].self)
        let known: Set<String> = ["baseAsset", "objects", "canvas", "background", "nextCounterNumber"]
        unknownFields = JSONObject(all.filter { !known.contains($0.key) })
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(baseAsset, forKey: .baseAsset)
        try container.encode(objects, forKey: .objects)
        try container.encode(canvas, forKey: .canvas)
        try container.encode(background, forKey: .background)
        try container.encode(nextCounterNumber, forKey: .nextCounterNumber)
        // Unknown fields merge at the envelope layer, which owns the
        // final JSON object; see ProjectStore payload encoding.
    }

    /// Full payload object including preserved unknown keys.
    func jsonObject() throws -> JSONObject {
        let data = try JSONEncoder().encode(self)
        var object = try JSONDecoder().decode([String: JSONValue].self, from: data)
        for (key, value) in unknownFields.storage {
            object[key] = value
        }
        return JSONObject(object)
    }

    public static func decode(from object: JSONObject) throws -> AnnotationPayload {
        let data = try JSONEncoder().encode(object.storage)
        return try JSONDecoder().decode(AnnotationPayload.self, from: data)
    }
}

/// One opened project: the editable document plus the envelope it came
/// from. Saving requires `.compatible`; newer majors open read-only.
public struct LoadedProject: Sendable {
    public var document: AnnotationDocument
    public var envelope: ProjectEnvelope
    public var compatibility: ProjectCompatibility
    public var sourceURL: URL?

    public init(
        document: AnnotationDocument, envelope: ProjectEnvelope, compatibility: ProjectCompatibility,
        sourceURL: URL? = nil
    ) {
        self.document = document
        self.envelope = envelope
        self.compatibility = compatibility
        self.sourceURL = sourceURL
    }

    public var canSave: Bool {
        compatibility == .compatible
    }
}

/// `.ocproj` package store: versioned manifest envelope, relative-path
/// assets, atomic stage-and-replace saves. Never overwrites stored
/// bytes on a failed load; never leaves a half-written package at the
/// destination on a failed save.
public enum ProjectStore {
    public static let fileExtension = "ocproj"

    // MARK: - Open

    public static func open(url: URL) throws -> LoadedProject {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw OCError(code: .projectCorrupt, details: ["reason": "not-a-package"])
        }
        let envelope = try readManifest(packageURL: url, fileManager: fileManager)
        let compatibility = ProjectCompatibility.negotiate(envelope, supportedKinds: [.annotation])
        guard compatibility == .compatible else {
            // Newer majors and foreign kinds refuse cleanly: no
            // document, no silent rewrite. The UI explains.
            if case .newerRequiresReader(let version) = compatibility {
                throw OCError(
                    code: .projectUnsupportedVersion,
                    details: ["version": String(version), "minimumReader": String(envelope.minimumReaderVersion)])
            }
            throw OCError(code: .projectCorrupt, details: ["reason": "unsupported-kind"])
        }
        let document = try assembleDocument(envelope: envelope, packageURL: url, fileManager: fileManager)
        return LoadedProject(document: document, envelope: envelope, compatibility: compatibility, sourceURL: url)
    }

    private static func readManifest(packageURL: URL, fileManager: FileManager) throws -> ProjectEnvelope {
        let manifestURL = packageURL.appendingPathComponent(
            ProjectPackageLayout.manifestFilename, isDirectory: false)
        let manifestData: Data
        do {
            let attributes = try fileManager.attributesOfItem(atPath: manifestURL.path)
            let size = (attributes[.size] as? Int) ?? 0
            guard size <= ProjectPackageLayout.maxManifestBytes else {
                throw OCError(code: .projectCorrupt, details: ["reason": "manifest-too-large"])
            }
            manifestData = try Data(contentsOf: manifestURL)
        } catch let error as OCError {
            throw error
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "manifest-unreadable"])
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ProjectEnvelope.self, from: manifestData)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "manifest-invalid"])
        }
    }

    private static func assembleDocument(
        envelope: ProjectEnvelope, packageURL: URL, fileManager: FileManager
    ) throws -> AnnotationDocument {
        let payload: AnnotationPayload
        do {
            payload = try AnnotationPayload.decode(from: envelope.payload)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "payload-invalid"])
        }
        let assets = try loadAssets(packageURL: packageURL, fileManager: fileManager)
        guard let base = assets[payload.baseAsset] else {
            throw OCError(code: .projectCorrupt, details: ["reason": "base-asset-missing"])
        }
        // Every referenced image asset must exist: silent content loss
        // is worse than an explicit failure.
        for object in payload.objects {
            if case .image(_, let image) = object {
                guard isSafeAssetKey(image.assetName), assets[image.assetName] != nil else {
                    throw OCError(
                        code: .projectCorrupt,
                        details: ["reason": "image-asset-missing", "asset": image.assetName])
                }
            }
        }
        if case .styled(let style) = payload.background,
            case .customImage(let assetName) = style.fill
        {
            guard isSafeAssetKey(assetName), assets[assetName] != nil else {
                throw OCError(
                    code: .projectCorrupt,
                    details: ["reason": "background-asset-missing", "asset": assetName])
            }
        }
        var imageAssets = assets
        imageAssets.removeValue(forKey: payload.baseAsset)
        imageAssets.removeValue(forKey: "\(ProjectPackageLayout.assetsDirectory)/base.png")
        imageAssets.removeValue(
            forKey: "\(ProjectPackageLayout.assetsDirectory)/\(ProjectPackageLayout.thumbnailFilename)")
        var document = AnnotationDocument(
            baseImage: base, objects: payload.objects, canvas: payload.canvas,
            background: payload.background, imageAssets: imageAssets,
            nextCounterNumber: payload.nextCounterNumber)
        document.markSaved()
        return document
    }

    private static func loadAssets(
        packageURL: URL, fileManager: FileManager
    ) throws -> [String: CGImage] {
        let assetsURL = packageURL.appendingPathComponent(ProjectPackageLayout.assetsDirectory, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: assetsURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw OCError(code: .projectCorrupt, details: ["reason": "assets-missing"])
        }
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: assetsURL.path)
        } catch {
            throw OCError(code: .projectCorrupt, details: ["reason": "assets-unreadable"])
        }
        guard names.count <= ProjectPackageLayout.maxAssetCount else {
            throw OCError(code: .projectCorrupt, details: ["reason": "too-many-assets"])
        }
        let resolvedPackage = packageURL.resolvingSymlinksInPath().standardized.path
        var assets: [String: CGImage] = [:]
        for name in names.sorted() {
            guard isSafeAssetName(name) else {
                throw OCError(code: .projectCorrupt, details: ["reason": "unsafe-asset-name"])
            }
            let fileURL = assetsURL.appendingPathComponent(name, isDirectory: false)
            // Symlink escape check: the resolved file must stay inside
            // the resolved package.
            let resolved = fileURL.resolvingSymlinksInPath().standardized.path
            guard resolved.hasPrefix(resolvedPackage + "/") || resolved == resolvedPackage else {
                throw OCError(code: .projectCorrupt, details: ["reason": "asset-escape", "asset": name])
            }
            let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path)
            let size = (attributes?[.size] as? Int) ?? 0
            guard size <= ProjectPackageLayout.maxAssetBytes else {
                throw OCError(code: .projectCorrupt, details: ["reason": "asset-too-large", "asset": name])
            }
            let key = "\(ProjectPackageLayout.assetsDirectory)/\(name)"
            // The thumbnail is derived output, not document state.
            if name == ProjectPackageLayout.thumbnailFilename {
                continue
            }
            guard let data = try? Data(contentsOf: fileURL), let image = AnnotationRaster.image(from: data) else {
                throw OCError(code: .projectCorrupt, details: ["reason": "asset-undecodable", "asset": name])
            }
            assets[key] = image
        }
        return assets
    }

    private static func isSafeAssetName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\\") && name != "." && name != ".."
            && !name.hasPrefix(".")
    }

    private static func isSafeAssetKey(_ key: String) -> Bool {
        let prefix = "\(ProjectPackageLayout.assetsDirectory)/"
        guard key.hasPrefix(prefix) else { return false }
        return isSafeAssetName(String(key.dropFirst(prefix.count)))
    }

    // MARK: - Save

    /// Saves `project` to `url` through a staged sibling directory and
    /// an atomic replace. The prior package (if any) stays intact until
    /// the commit succeeds. Refuses newer-major projects.
    public static func save(_ project: LoadedProject, to url: URL, appVersion: String) throws -> LoadedProject {
        guard project.canSave else {
            throw OCError(code: .projectUnsupportedVersion, details: ["reason": "read-only-newer"])
        }
        var project = project
        let fileManager = FileManager.default
        let parent = url.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(
            ".\(url.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: staging.appendingPathComponent(ProjectPackageLayout.assetsDirectory, isDirectory: true),
                withIntermediateDirectories: true)
            try writeAssets(of: project.document, packageURL: staging)
            let payload = AnnotationPayload(
                objects: project.document.objects, canvas: project.document.canvas,
                background: project.document.background,
                nextCounterNumber: project.document.nextCounterNumber,
                unknownFields: previousUnknownFields(project.envelope))
            var envelope = project.envelope
            envelope.formatVersion = ProjectEnvelope.currentFormatVersion
            envelope.minimumReaderVersion = ProjectEnvelope.currentFormatVersion
            envelope.kind = .annotation
            envelope.appVersion = appVersion
            envelope.payload = try payload.jsonObject()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let manifest = try encoder.encode(envelope)
            try manifest.write(
                to: staging.appendingPathComponent(ProjectPackageLayout.manifestFilename, isDirectory: false),
                options: .atomic)
            try commitStagedPackage(from: staging, to: url)
        } catch let error as OCError {
            try? fileManager.removeItem(at: staging)
            throw error
        } catch {
            try? fileManager.removeItem(at: staging)
            throw OCError(code: .fileCommitFailed, recovery: .retry, details: ["underlying": String(describing: error)])
        }
        project.document.markSaved()
        project.sourceURL = url
        return project
    }

    private static func previousUnknownFields(_ envelope: ProjectEnvelope) -> JSONObject {
        (try? AnnotationPayload.decode(from: envelope.payload))?.unknownFields ?? [:]
    }

    private static func referencedAssetNames(in document: AnnotationDocument) -> Set<String> {
        var referenced: Set<String> = []
        for object in document.objects {
            if case .image(_, let image) = object {
                referenced.insert(image.assetName)
            }
        }
        if case .styled(let style) = document.background,
            case .customImage(let assetName) = style.fill
        {
            referenced.insert(assetName)
        }
        return referenced
    }

    private static func writeAssets(of document: AnnotationDocument, packageURL: URL) throws {
        let assetsURL = packageURL.appendingPathComponent(ProjectPackageLayout.assetsDirectory, isDirectory: true)
        guard let baseData = AnnotationRaster.pngData(document.baseImage) else {
            throw OCError(code: .encodeFailed, details: ["asset": "base"])
        }
        try baseData.write(to: assetsURL.appendingPathComponent("base.png", isDirectory: false), options: .atomic)
        let referenced = referencedAssetNames(in: document)
        // GC unreferenced PNGs on save without dropping in-memory assets,
        // so undo before save keeps removed images restorable.
        for name in document.imageAssets.keys.sorted() where referenced.contains(name) {
            let filename = URL(fileURLWithPath: name).lastPathComponent
            // Derived/primary files are always written from dedicated state.
            if filename == "base.png" || filename == ProjectPackageLayout.thumbnailFilename {
                continue
            }
            guard isSafeAssetName(filename), let image = document.imageAssets[name],
                let data = AnnotationRaster.pngData(image)
            else {
                throw OCError(code: .encodeFailed, details: ["asset": name])
            }
            try data.write(to: assetsURL.appendingPathComponent(filename, isDirectory: false), options: .atomic)
        }
        // Derived thumbnail for browsers: small flattened preview.
        if let flattened = AnnotationRenderer.render(document),
            let thumbnail = thumbnailPNG(flattened)
        {
            try? thumbnail.write(
                to: assetsURL.appendingPathComponent(ProjectPackageLayout.thumbnailFilename, isDirectory: false),
                options: .atomic)
        }
    }

    private static func thumbnailPNG(_ flattened: CGImage) -> Data? {
        let longest = max(flattened.width, flattened.height, 1)
        let factor = min(1, 512.0 / Double(longest))
        let size = CGSize(
            width: max(Double(flattened.width) * factor, 1),
            height: max(Double(flattened.height) * factor, 1))
        guard let preview = AnnotationRaster.resample(flattened, to: size) else {
            return nil
        }
        return AnnotationRaster.pngData(preview)
    }

    private static func commitStagedPackage(from staging: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: destination)
        }
    }

    /// Removes abandoned `.<name>.staging-*` siblings. Returns removals.
    /// Recovery snapshots use a different prefix and are never touched.
    public static func reconcileStagedPackages(in directory: URL) -> Int {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return 0
        }
        var removed = 0
        for name in names where name.hasPrefix(".") && name.contains(".staging-") {
            do {
                try fileManager.removeItem(at: directory.appendingPathComponent(name, isDirectory: true))
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }
}
