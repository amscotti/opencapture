import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCExport
import OCSettings
import UniformTypeIdentifiers

/// Import-router verdict for one dropped or opened URL.
public enum ImportedSource: Sendable {
    case project(LoadedProject)
    case image(CGImage, Data)
}

/// One accepted import, reported to the app for history recording
/// (HIST-05). The editor never imports the history engine; the app
/// maps this value onto a history draft.
public struct ImportedRecord: Sendable {
    public enum Kind: Sendable {
        case image
        case project
    }

    public let kind: Kind
    public let name: String
    public let sourceURL: URL
    /// Original file bytes for images; nil for projects.
    public let imageData: Data?
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Package thumbnail for projects; nil for images (the history
    /// store renders image thumbnails itself).
    public let thumbnailData: Data?

    public init(
        kind: Kind, name: String, sourceURL: URL, imageData: Data? = nil,
        pixelWidth: Int = 0, pixelHeight: Int = 0, thumbnailData: Data? = nil
    ) {
        self.kind = kind
        self.name = name
        self.sourceURL = sourceURL
        self.imageData = imageData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.thumbnailData = thumbnailData
    }
}

/// The editor document controller (custom document management, chosen
/// over NSDocument in ADR-0007): one window per document, the shared
/// import router, Open Recent, exit wiring (save/export/copy/drag),
/// and crash-recovery reconciliation.
@MainActor
public final class EditorDocumentController {
    let settings: SettingsStore
    let pipeline: ExportPipeline
    let recoveryDirectory: URL
    let appVersion: String

    /// Open windows by document key: source file path, or a transient
    /// UUID for unsaved captures.
    var windows: [String: EditorWindowController] = [:]
    /// Capture identities survive project Save/Save As and rapid opens.
    var sourceDocuments: [UUID: String] = [:]
    var openingDocuments: Set<String> = []
    /// Drag-out temp files per document, deleted on close.
    var dragFiles: [String: [URL]] = [:]
    /// Recovery snapshot a window owns (deleted on close; the work is
    /// then either saved elsewhere or explicitly discarded).
    var snapshotSources: [String: URL] = [:]
    /// Temporary working copies opened from History, deleted on close.
    var tempWorkingCopies: [String: URL] = [:]
    var untitledCounter = 0

    /// Surfaced to the app for open failures (alert presentation).
    public var onOpenError: ((OCError) -> Void)?
    /// Screen sampler injected by the app (capture-backed).
    public var screenSampler: (any ScreenColorSampling)?
    /// Accepted imports, reported for history recording. Set by the app.
    public var onImport: ((ImportedRecord) -> Void)?
    /// Movie files routed to the recording import/trim path. Set by
    /// the app; movies never open as editor documents.
    public var onMovieURL: ((URL) -> Void)?
    /// Editor pin requests (⌥-drag, Pin menu). Set by the app, which
    /// owns the pin fleet.
    public var onPinImage: ((CGImage, String) -> Void)?

    public init(
        settings: SettingsStore,
        pipeline: ExportPipeline,
        recoveryDirectory: URL,
        appVersion: String
    ) {
        self.settings = settings
        self.pipeline = pipeline
        self.recoveryDirectory = recoveryDirectory
        self.appVersion = appVersion
    }

    // MARK: - Import router

    /// Routes opened URLs: `.ocproj` packages open as projects, image
    /// files open as new documents, and movie files report through
    /// `onMovieURL` for the recording import/trim path. Unknown types
    /// report an error.
    public func open(urls: [URL]) async {
        for url in urls {
            if SupportedMediaTypes.isMovieFile(url) {
                onMovieURL?(url)
                continue
            }
            if Self.isHistoryWorkingCopy(url) {
                await openHistoryProject(url: url)
                continue
            }
            do {
                let source = try importSource(url: url)
                switch source {
                case .project(let project):
                    let name = url.deletingPathExtension().lastPathComponent
                    openProject(project, url: url, name: name)
                    onImport?(
                        ImportedRecord(
                            kind: .project, name: name, sourceURL: url,
                            thumbnailData: Self.packageThumbnail(url: url)))
                case .image(let image, let data):
                    let name = url.deletingPathExtension().lastPathComponent
                    openImage(image, name: name)
                    onImport?(
                        ImportedRecord(
                            kind: .image, name: name, sourceURL: url, imageData: data,
                            pixelWidth: image.width, pixelHeight: image.height))
                }
            } catch let error as OCError {
                onOpenError?(error)
            } catch {
                onOpenError?(OCError(code: .projectCorrupt, details: ["url": url.lastPathComponent]))
            }
        }
    }

    /// Reads the derived package thumbnail for history, when present.
    private static func packageThumbnail(url: URL) -> Data? {
        let thumbnail =
            url
            .appendingPathComponent(ProjectPackageLayout.assetsDirectory, isDirectory: true)
            .appendingPathComponent(ProjectPackageLayout.thumbnailFilename, isDirectory: false)
        guard let data = try? Data(contentsOf: thumbnail), !data.isEmpty else {
            return nil
        }
        return data
    }

    /// Opens a file picker for images, movies, and projects. Movies
    /// route to the recording import/trim path via `onMovieURL`.
    public func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes =
            SupportedOpenTypes.imageContentTypes
            + SupportedOpenTypes.movieContentTypes
            + [UTType(filenameExtension: SupportedMediaTypes.projectExtension)]
            .compactMap { $0 }
        guard panel.runModal() == .OK else {
            return
        }
        Task {
            await open(urls: panel.urls)
        }
    }

    /// Pastes an image from the clipboard into a new document. Returns
    /// false when the clipboard holds no image.
    @discardableResult
    public func openClipboardImage() -> Bool {
        let pasteboard = NSPasteboard.general
        let image: CGImage?
        if let tiff = pasteboard.data(forType: .tiff), let nsImage = NSImage(data: tiff) {
            image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else if let png = pasteboard.data(forType: .png), let decoded = AnnotationRaster.image(from: png) {
            image = decoded
        } else {
            image = nil
        }
        guard let image else {
            return false
        }
        openImage(image, name: clipboardDocumentName())
        return true
    }

    /// Pastes movie files from the clipboard into the recording
    /// import/trim path (REC-14). Returns false when the clipboard
    /// holds no movie file URL.
    @discardableResult
    public func openClipboardMovie() -> Bool {
        let pasteboard = NSPasteboard.general
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        let movies = urls.filter { SupportedMediaTypes.isMovieFile($0) }
        guard !movies.isEmpty else {
            return false
        }
        for url in movies {
            onMovieURL?(url)
        }
        return true
    }

    private func importSource(url: URL) throws -> ImportedSource {
        if url.pathExtension.lowercased() == SupportedMediaTypes.projectExtension {
            return .project(try ProjectStore.open(url: url))
        }
        guard SupportedMediaTypes.isImageFile(url) else {
            throw OCError(
                code: .annotationInvalid, details: ["reason": "unsupported-type", "url": url.lastPathComponent])
        }
        let data = try Data(contentsOf: url)
        guard data.count <= ProjectPackageLayout.maxAssetBytes, let image = AnnotationRaster.image(from: data) else {
            throw OCError(code: .projectCorrupt, details: ["reason": "image-undecodable"])
        }
        return .image(image, data)
    }

    // MARK: - Open

    /// Opens an image. A stable source identity reuses its current edited
    /// document, including after the document has been saved to a project.
    public func openImage(_ image: CGImage, name: String, sourceID: UUID? = nil) {
        let key =
            sourceID.flatMap { sourceDocuments[$0] }
            ?? sourceID.map { "capture-\($0.uuidString)" } ?? "transient-\(UUID().uuidString)"
        if let existing = windows[key] {
            existing.focus()
            return
        }
        guard openingDocuments.insert(key).inserted else { return }
        if let sourceID { sourceDocuments[sourceID] = key }
        let document = AnnotationDocument(baseImage: image)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: appVersion, payload: [:])
        let project = LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
        Task {
            defer { openingDocuments.remove(key) }
            let snapshot = await settings.current()
            var tuned = project
            tuned.document.nextCounterNumber = snapshot.counterStartNumber
            self.present(project: tuned, key: key, name: name, settings: snapshot, recovered: false)
        }
    }

    private func openProject(_ project: LoadedProject, url: URL, name: String) {
        let key = url.standardizedFileURL.path
        if let existing = windows[key] {
            existing.focus()
            return
        }
        var keyed = project
        keyed.sourceURL = url
        Task {
            let snapshot = await settings.current()
            self.present(project: keyed, key: key, name: name, settings: snapshot, recovered: false)
            await self.addRecent(url.path)
        }
    }

    func present(
        project: LoadedProject, key: String, name: String, settings snapshot: OCSettingsSnapshot, recovered: Bool
    ) {
        if let existing = windows[key] {
            existing.focus()
            return
        }
        let displayName = recovered ? "\(EditorStrings.recoveredPrefix) — \(name)" : name
        let model = EditorModel(project: project, documentName: displayName, settings: snapshot)
        if recovered { model.project.document.markRecovered() }
        model.screenSampler = screenSampler
        wireExits(model: model, key: key, name: name)
        let recoveryURL =
            snapshotSources[key]
            ?? recoveryDirectory
            .appendingPathComponent("\(key.slugifiedDocumentKey).ocproj", isDirectory: true)
        snapshotSources[key] = recoveryURL
        let controller = EditorWindowController(
            model: model,
            recoveryURL: recoveryURL,
            backgroundPresets: backgroundPresetRows(from: snapshot),
            onApplyBackgroundPreset: { [weak model] row in
                model?.setBackground(.styled(row.style))
            },
            onCombine: { [weak self, weak model] in self?.combineImagePicker(model: model) },
            onBackgroundCustomImage: { [weak self, weak model] in self?.backgroundImagePicker(model: model) })
        controller.onClose = { [weak self] in
            self?.closed(key: key)
        }
        controller.onReloadRequested = { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, let url = model.project.sourceURL else {
                    return
                }
                do {
                    let reloaded = try ProjectStore.open(url: url)
                    model.replaceProject(reloaded)
                } catch let error as OCError {
                    self.onOpenError?(error)
                } catch {
                    self.onOpenError?(OCError(code: .projectCorrupt))
                }
            }
        }
        windows[key] = controller
        controller.show()
    }

    func closed(key: String) {
        windows.removeValue(forKey: key)
        sourceDocuments = sourceDocuments.filter { $0.value != key }
        if let urls = dragFiles.removeValue(forKey: key) {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let snapshot = snapshotSources.removeValue(forKey: key) {
            try? FileManager.default.removeItem(at: snapshot)
        }
        if let tempCopy = tempWorkingCopies.removeValue(forKey: key) {
            try? FileManager.default.removeItem(at: tempCopy)
        }
    }

    // MARK: - Introspection (tests)

    public var openDocumentCount: Int {
        windows.count
    }

    private func clipboardDocumentName() -> String {
        untitledCounter += 1
        return "Clipboard \(untitledCounter)"
    }
}

extension String {
    /// Filesystem-safe slug for recovery snapshot and drag names. A
    /// hash suffix keeps truncated keys distinct.
    var slugifiedDocumentKey: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let slug = unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
        let trimmed = String(slug.prefix(48))
        let hash = abs(hashValue)
        return trimmed.isEmpty ? String(hash) : "\(trimmed)-\(hash)"
    }
}
