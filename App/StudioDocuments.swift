import AppKit
import Foundation
import OCCore
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCStudio
import OCUIStudio
import UniformTypeIdentifiers

/// Studio documents for the composition root: opens retained bundles
/// and flat movies as editable projects, hosts one window per
/// project, and wires save/export/history through the Studio engine.
/// Mirrors `EditorDocumentController` ownership: the app delegate owns
/// one instance and routes `.ocproj` URLs here by envelope kind.
@MainActor
final class StudioDocumentController {
    /// Managed workspace for Studio packages (never a user export
    /// destination; history owns restorable copies separately).
    let workspace: URL
    let appVersion: String

    /// Reports open failures to the host alert path.
    var onOpenError: ((OCError) -> Void)?
    /// Records a saved project in history (retention-checked by the host).
    var onRecordProject: ((URL) -> Void)?

    private var windows: [String: StudioWindowController] = [:]
    private var unsavedWorkspaces: Set<String> = []
    private let exports = StudioExportCoordinator()

    init(workspace: URL, appVersion: String) {
        self.workspace = workspace
        self.appVersion = appVersion
    }

    // MARK: - Open

    /// Opens stored Studio packages. Non-Studio URLs are ignored
    /// here (the router sends them to the annotation editor).
    func open(urls: [URL]) async {
        for url in urls {
            guard StudioStore.isStudioProject(url: url) else {
                continue
            }
            do {
                let loaded = try StudioStore.open(packageURL: url)
                present(loaded: loaded, name: url.deletingPathExtension().lastPathComponent)
            } catch let error as OCError {
                onOpenError?(error)
            } catch {
                onOpenError?(OCError(code: .projectCorrupt, details: ["url": url.lastPathComponent]))
            }
        }
    }

    /// Creates a project from a retained source bundle and opens it.
    /// Returns true only when the bundle was safely imported into a
    /// workspace package.
    @discardableResult
    func openBundle(_ url: URL, filename: String) async -> Bool {
        do {
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
            let package = uniquePackageURL(
                basename: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent)
            let loaded = try await StudioStore.createFromBundle(bundleURL: url, packageURL: package)
            unsavedWorkspaces.insert(loaded.packageURL.path)
            present(loaded: loaded, name: package.deletingPathExtension().lastPathComponent)
            return true
        } catch let error as OCError {
            onOpenError?(error)
            return false
        } catch {
            onOpenError?(OCError(code: .projectCorrupt, details: ["url": url.lastPathComponent]))
            return false
        }
    }

    /// Creates a flat project from one movie file and opens it.
    func openMovie(_ url: URL, filename: String) async {
        do {
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
            let package = uniquePackageURL(
                basename: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent)
            let loaded = try await StudioStore.createFromImport(movieURL: url, packageURL: package)
            unsavedWorkspaces.insert(loaded.packageURL.path)
            present(loaded: loaded, name: package.deletingPathExtension().lastPathComponent)
        } catch let error as OCError {
            onOpenError?(error)
        } catch {
            onOpenError?(OCError(code: .projectCorrupt, details: ["url": url.lastPathComponent]))
        }
    }

    // MARK: - Present

    private func present(loaded: LoadedStudioProject, name: String) {
        let key = loaded.packageURL.path
        if let existing = windows[key] {
            existing.show()
            return
        }
        let journal: EventJournal
        do {
            journal = try loaded.loadJournal()
        } catch let error as OCError {
            cleanupUnsaved(loaded.packageURL)
            onOpenError?(error)
            return
        } catch {
            cleanupUnsaved(loaded.packageURL)
            onOpenError?(OCError(code: .projectCorrupt))
            return
        }
        let model = StudioDocumentModel(
            document: loaded.document, journal: journal,
            capabilities: StudioCapabilities.resolve(
                files: loaded.document.source.files, kind: loaded.document.source.kind, mixedAudio: false),
            packageURL: loaded.packageURL)
        model.backgroundImages = (try? loaded.loadBackgroundAssets()) ?? [:]
        let controller = StudioWindowController(model: model, title: name, exports: exports)
        windows[key] = controller
        controller.onClose = { [weak self] in
            guard let self else { return }
            _ = self.windows.removeValue(forKey: key)
            self.cleanupUnsaved(loaded.packageURL)
        }
        wire(model: model, controller: controller, packageURL: loaded.packageURL)
        // Flat imports probe for a mixed audio track asynchronously;
        // bundles already know their tracks from the file set.
        if loaded.document.source.kind == .flatImport {
            Task { [weak model] in
                let screenURL = loaded.packageURL
                    .appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
                    .appendingPathComponent(loaded.document.source.files.screen)
                let hasAudio = (try? await MovieProbe.probe(url: screenURL).hasMicAudio) ?? false
                await MainActor.run {
                    model?.capabilities = StudioCapabilities.resolve(
                        files: loaded.document.source.files, kind: .flatImport, mixedAudio: hasAudio)
                }
            }
        }
        controller.show()
    }

    private func wire(model: StudioDocumentModel, controller: StudioWindowController, packageURL: URL) {
        let sources = packageURL.appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
        let files = model.document.source.files
        model.configurePreview(
            screenURL: sources.appendingPathComponent(files.screen),
            cameraURL: files.camera.map { sources.appendingPathComponent($0) },
            backgroundAssets: model.backgroundImages)
        model.onSave = { [weak self, weak controller, weak model] document in
            _ = try StudioStore.save(
                document: document,
                packageURL: packageURL,
                appVersion: self?.appVersion ?? "0.1.0",
                pendingAssets: model?.pendingBackgroundAssets ?? [:])
            self?.unsavedWorkspaces.remove(packageURL.path)
            self?.onRecordProject?(packageURL)
            controller?.refreshDirtyDot()
        }
        model.audioClipProvider = { document, package, time in
            try await Self.renderAudioClip(document: document, packageURL: package, from: time)
        }
        model.customBackgroundPicker = { Self.pickCustomBackground() }
        controller.setDestinationPicker { Self.pickExportDestination(packageURL: packageURL) }
        model.exportPreparation = { [weak model] in
            guard let model else {
                throw OCError(code: .studioRenderFailed, details: ["reason": "closed"])
            }
            // The export captures an immutable revision up front:
            // edits during rendering create a newer document revision
            // without disturbing the running export.
            let revision = try StudioExportRevision.capture(
                document: model.document,
                packageURL: packageURL,
                backgroundAssets: model.backgroundImages)
            return { preset, destination, progress, isCancelled in
                let report = StudioHardware.probe(codec: preset.codec)
                try await StudioRenderer.export(
                    revision: revision, preset: preset, outputURL: destination,
                    progress: progress, isCancelled: isCancelled)
                return report
            }
        }
    }

    /// Renders a bounded mixed-audio preview clip through the same
    /// gain map as export (30s window, temp file).
    static func renderAudioClip(document: StudioProjectDocument, packageURL: URL, from time: Double) async throws -> URL
    {
        let loaded = try StudioStore.open(packageURL: packageURL)
        let journal = try loaded.loadJournal()
        let revision = StudioExportRevision(document: document, packageURL: packageURL, journal: journal)
        let plan = AudioMixPlan.build(revision: revision)
        guard plan.hasTracks else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "no-audio"])
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-clip-\(UUID().uuidString).m4a")
        do {
            try await AudioMixer.mixWindow(plan: plan, start: time, duration: 30, outputURL: url)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func pickCustomBackground() -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .bmp]
        guard panel.runModal() == .OK else {
            return nil
        }
        return panel.url
    }

    private static func pickExportDestination(packageURL: URL) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = packageURL.deletingPathExtension().lastPathComponent + ".mp4"
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        return url
    }

    private func uniquePackageURL(basename: String) -> URL {
        let safe = basename.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = safe.isEmpty ? "studio" : safe
        var candidate = workspace.appendingPathComponent("\(base).ocproj", isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = workspace.appendingPathComponent("\(base)-\(counter).ocproj", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    private func cleanupUnsaved(_ packageURL: URL) {
        if unsavedWorkspaces.remove(packageURL.path) != nil {
            try? FileManager.default.removeItem(at: packageURL)
        }
    }
}

/// Studio composition wiring. Lives here (not in the shared wiring
/// file) so Studio's callbacks stay with their owner; the delegate
/// calls `wireStudio` once after the shared workflow wiring.
extension AppDelegate {
    @MainActor
    func wireStudio() {
        studioDocuments.onOpenError = { AlertPresenter.show($0) }
        studioDocuments.onRecordProject = { [weak self] packageURL in
            Task { [weak self] in await self?.recordStudioProject(packageURL) }
        }
        session.studioOpen = StudioOpenHandlers(
            historyProject: { [weak self] url in
                Task { [weak self] in await self?.studioDocuments.open(urls: [url]) }
            },
            bundle: { [weak self] url, filename in
                Task { [weak self] in await self?.studioDocuments.openBundle(url, filename: filename) }
            },
            movie: { [weak self] url, filename in
                Task { [weak self] in await self?.studioDocuments.openMovie(url, filename: filename) }
            })
        Task { @MainActor [weak self] in
            await self?.session.recoverPendingRecordings(studioDocuments: self?.studioDocuments)
        }
    }

    /// Records a saved Studio project in history (retention-checked;
    /// deduplicates per package URL and cleans prior clones).
    @MainActor
    private func recordStudioProject(_ packageURL: URL) async {
        let snapshot = await settingsStore.current()
        guard snapshot.historyRetention != .off else {
            return
        }
        await historyStore.setRetention(snapshot.historyRetention)
        let prior = await historyStore.entries(kind: .studio).filter { $0.dedupeKey == packageURL.path }
        let displayName = packageURL.deletingPathExtension().lastPathComponent
        let thumbnail = await studioPoster(packageURL: packageURL)
        let draft = HistoryDraft(
            kind: .studio, displayName: displayName,
            filename: packageURL.lastPathComponent,
            asset: .project(sourceURL: packageURL, thumbnailData: thumbnail),
            dedupeKey: packageURL.path)
        do {
            let recorded = try await historyStore.record(draft)
            for old in prior where old.id != recorded.id {
                await historyStore.delete(id: old.id)
            }
        } catch {
            OCLog.capture.error("history studio record failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Poster frame for a Studio history entry (screen track midpoint).
    private func studioPoster(packageURL: URL) async -> Data? {
        guard
            let loaded = try? StudioStore.open(packageURL: packageURL),
            let frame = await MovieProbe.thumbnail(
                url: loaded.packageURL
                    .appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
                    .appendingPathComponent(loaded.document.source.files.screen),
                at: loaded.document.source.duration / 2)
        else {
            return nil
        }
        return try? HistoryThumbnail.pngData(for: frame)
    }
}
