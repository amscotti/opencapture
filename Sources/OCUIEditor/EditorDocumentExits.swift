import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCExport
import OCPlatform
import OCSettings
import UniformTypeIdentifiers

/// Exit wiring for editor documents: save/export/drag,
/// image pickers, preset rows, recents, and recovery.
@MainActor
extension EditorDocumentController {
    // MARK: - Exits

    func wireExits(model: EditorModel, key: String, name: String) {
        model.exits.updateSettings = { [weak self] mutate in
            Task {
                try? await self?.settings.update(mutate)
            }
        }
        model.exits.onSaveProject = { [weak self, weak model] in
            Task { @MainActor in
                _ = self?.saveProject(model: model, key: key, name: name, saveAs: false)
            }
        }
        model.exits.onSaveProjectAs = { [weak self, weak model] in
            Task { @MainActor in
                _ = self?.saveProject(model: model, key: key, name: name, saveAs: true)
            }
        }
        model.exits.onSaveProjectAndClose = { [weak self, weak model] in
            Task { @MainActor in
                if self?.saveProject(model: model, key: key, name: name, saveAs: false) == true {
                    model?.exits.requestClose()
                }
            }
        }
        model.exits.onExportImage = { [weak self, weak model] in
            Task { @MainActor in self?.exportImage(model: model, name: name) }
        }
        // ⌥-drag and the Pin menu route the flattened render to the
        // app-owned pin fleet; the editor never owns pins itself.
        model.exits.onPinRequest = { [weak self, weak model] in
            Task { @MainActor in
                guard let flattened = model?.flattenedImage() else {
                    return
                }
                self?.onPinImage?(flattened, name)
            }
        }
        wireExitOutputs(model: model, key: key, name: name)
    }

    /// Share, print, and drag exits. Share and Print consume the same
    /// flattened render as export, so opaque redactions hold on every
    /// exit path.
    private func wireExitOutputs(model: EditorModel, key: String, name: String) {
        model.exits.onShare = { [weak self] in
            Task { @MainActor in
                self?.shareDocument(key: key)
            }
        }
        model.exits.onPrint = { [weak self, weak model] in
            Task { @MainActor in
                guard let flattened = model?.flattenedImage() else {
                    return
                }
                do {
                    try PrintService.print(image: flattened, title: name)
                } catch let error as OCError {
                    self?.onOpenError?(error)
                } catch {
                    self?.onOpenError?(OCError(code: .printFailed))
                }
            }
        }
        // Drag preparation is synchronous and always runs on the main
        // thread (SwiftUI drag source), so assuming isolation is sound.
        model.exits.dragFileURL = { [weak self] in
            MainActor.assumeIsolated { () -> URL? in
                guard let self else {
                    return nil
                }
                return self.stageDragFile(key: key)
            }
        }
    }

    private func saveProject(model: EditorModel?, key: String, name: String, saveAs: Bool) -> Bool {
        guard let model else {
            return false
        }
        model.finishTextEditing()
        guard model.project.canSave else {
            model.presentedError = ErrorPresentation.present(
                OCError(code: .projectUnsupportedVersion))
            return false
        }
        let destination: URL
        if !saveAs, let source = model.project.sourceURL {
            destination = source
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: ProjectStore.fileExtension)].compactMap { $0 }
            panel.nameFieldStringValue = "\(name).\(ProjectStore.fileExtension)"
            guard panel.runModal() == .OK, let url = panel.url else {
                return false
            }
            destination = url
        }
        let destinationKey = destination.standardizedFileURL.path
        if let other = windows[destinationKey], other !== windows[key] {
            model.presentedError = ErrorPresentation.present(
                OCError(code: .fileCommitFailed, recovery: .chooseDifferentLocation))
            return false
        }
        do {
            _ = try ProjectStore.save(model.project, to: destination, appVersion: appVersion)
            model.markSaved(sourceURL: destination)
            model.documentName = destination.deletingPathExtension().lastPathComponent
            windows[key]?.noteSaved()
            rekeySavedDocument(from: key, to: destinationKey, model: model)
            Task {
                await addRecent(destination.path)
            }
            return true
        } catch let error as OCError {
            model.presentedError = ErrorPresentation.present(error)
        } catch {
            model.presentedError = ErrorPresentation.present(OCError(code: .fileCommitFailed, recovery: .retry))
        }
        return false
    }

    /// Every exit and owned temporary asset follows the document's new
    /// key, for both a first save and Save As. Capturing the old key in
    /// close/drag callbacks leaves a closed window retained forever.
    private func rekeySavedDocument(from oldKey: String, to newKey: String, model: EditorModel) {
        guard let controller = windows.removeValue(forKey: oldKey) else {
            return
        }
        windows[newKey] = controller
        for (sourceID, key) in sourceDocuments where key == oldKey {
            sourceDocuments[sourceID] = newKey
        }
        if oldKey != newKey {
            if let files = dragFiles.removeValue(forKey: oldKey) {
                dragFiles[newKey] = files
            }
            if let snapshot = snapshotSources.removeValue(forKey: oldKey) {
                snapshotSources[newKey] = snapshot
            }
            if let tempCopy = tempWorkingCopies.removeValue(forKey: oldKey) {
                tempWorkingCopies[newKey] = tempCopy
            }
        }
        wireExits(model: model, key: newKey, name: model.documentName)
        controller.onClose = { [weak self] in
            self?.closed(key: newKey)
        }
    }

    private func exportImage(model: EditorModel?, name: String) {
        guard let model, let flattened = model.flattenedImage() else {
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.nameFieldStringValue = "\(name).png"
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        let format = ExportImageFormat(fileExtension: url.pathExtension) ?? .png
        // Sample ⌥ at click time: the encode below suspends, and the
        // user's held modifiers at completion are meaningless (ANN-20).
        let optionHeldAtClick = NSEvent.modifierFlags.contains(.option)
        Task {
            let snapshot = await settings.current()
            let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
            do {
                let prepared = try await pipeline.prepareFile(
                    image: flattened,
                    filename: url.lastPathComponent,
                    format: format, quality: quality)
                try await pipeline.commit(prepared, to: url)
                model.toastCenter.show(EditorStrings.exportedNotice)
                // Keep-open by default; ⌥ forces keep-open when the
                // close-after-export preference is on.
                if model.closeAfterExport, !optionHeldAtClick {
                    model.exits.requestClose()
                }
            } catch let error as OCError {
                model.presentedError = ErrorPresentation.present(error)
            } catch {
                model.presentedError = ErrorPresentation.present(
                    OCError(code: .outputFailed, recovery: .retry))
            }
        }
    }

    /// Shares the staged flattened file through the system picker,
    /// anchored to the document window. Failures surface as alerts.
    private func shareDocument(key: String) {
        guard let url = stageDragFile(key: key),
            let view = windows[key]?.window.contentView
        else {
            onOpenError?(OCError(code: .shareFailed, recovery: .retry))
            return
        }
        if !ShareService().showFile(url, from: view) {
            onOpenError?(OCError(code: .shareFailed, recovery: .retry))
        }
    }

    /// Stages the flattened file for drag-out. Returns the staged URL;
    /// the file is deleted when the document closes. Drag payloads are
    /// plain temp files rather than journaled leases: preparing them
    /// must be synchronous (the drag starts now), and they are never
    /// committed anywhere.
    private func stageDragFile(key: String) -> URL? {
        guard let controller = windows[key], let flattened = controller.model.flattenedImage() else {
            return nil
        }
        guard let png = AnnotationRaster.pngData(flattened) else {
            return nil
        }
        let safe = controller.model.documentName.slugifiedDocumentKey
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("opencapture-drag-\(safe)-\(UUID().uuidString).png", isDirectory: false)
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        dragFiles[key, default: []].append(url)
        return url
    }

    // MARK: - Panels

    func combineImagePicker(model: EditorModel?) {
        guard let model else {
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .bmp, .gif]
        guard panel.runModal() == .OK else {
            return
        }
        for url in panel.urls {
            do {
                let image = try GuardedImageLoader.loadImage(from: url)
                model.dropImage(image)
            } catch let error as OCError {
                model.presentedError = ErrorPresentation.present(error)
            } catch {
                model.presentedError = ErrorPresentation.present(
                    OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"]))
            }
        }
    }

    func backgroundImagePicker(model: EditorModel?) {
        guard let model else {
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .bmp]
        guard panel.runModal() == .OK, let url = panel.urls.first else {
            return
        }
        do {
            let image = try GuardedImageLoader.loadImage(from: url)
            model.addBackgroundCustomImage(asset: image)
        } catch let error as OCError {
            model.presentedError = ErrorPresentation.present(error)
        } catch {
            model.presentedError = ErrorPresentation.present(
                OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"]))
        }
    }

    // MARK: - Presets and recents

    func backgroundPresetRows(from snapshot: OCSettingsSnapshot) -> [BackgroundPresetRow] {
        snapshot.backgroundPresets.compactMap { envelope in
            guard let payload = BackgroundPresets.decode(envelope) else {
                return nil
            }
            return BackgroundPresetRow(
                id: "\(envelope.name)-\(envelope.createdAt.timeIntervalSince1970)",
                name: envelope.name, style: payload.style)
        }
    }

    func addRecent(_ path: String) async {
        try? await settings.update { snapshot in
            snapshot.recentProjects.removeAll { $0 == path }
            snapshot.recentProjects.insert(path, at: 0)
            if snapshot.recentProjects.count > 10 {
                snapshot.recentProjects = Array(snapshot.recentProjects.prefix(10))
            }
        }
    }

    // MARK: - Recovery

    /// Reopens every recovery snapshot left by an interrupted session.
    /// Called once at launch. Recovered documents open unsaved (Save
    /// routes to Save As); their snapshot is deleted on close, when the
    /// work is either saved elsewhere or explicitly discarded.
    public func reconcileRecovery() {
        // Launch-time sweep of abandoned staging directories left by
        // interrupted saves (the engine helper had no caller until now).
        _ = ProjectStore.reconcileStagedPackages(in: recoveryDirectory)
        let snapshots = Self.recoverySnapshots(in: recoveryDirectory)
        for url in snapshots {
            do {
                var project = try ProjectStore.open(url: url)
                project.sourceURL = nil
                let key = "recovered-\(url.standardizedFileURL.path)"
                guard windows[key] == nil, openingDocuments.insert(key).inserted else {
                    continue
                }
                snapshotSources[key] = url
                Task {
                    defer { openingDocuments.remove(key) }
                    let snapshot = await settings.current()
                    self.present(
                        project: project, key: key,
                        name: url.deletingPathExtension().lastPathComponent,
                        settings: snapshot, recovered: true)
                }
            } catch let error as OCError where error.code == .projectCorrupt {
                try? FileManager.default.removeItem(at: url)
                continue
            } catch {
                continue
            }
        }
    }

    static func recoverySnapshots(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return
            names
            .filter { $0.hasSuffix(".ocproj") }
            .sorted()
            .map { directory.appendingPathComponent($0, isDirectory: true) }
    }

    /// Opens a staged project package from History: bypasses `onImport` and
    /// Recent Projects, clears `sourceURL` so Save prompts for a real
    /// destination, and deletes the temporary staging copy on close.
    public func openHistoryProject(url: URL, displayName: String? = nil) async {
        do {
            var project = try ProjectStore.open(url: url)
            project.sourceURL = nil
            let standardized = url.standardizedFileURL
            let key = "history-\(standardized.path)"
            let name = displayName ?? standardized.deletingPathExtension().lastPathComponent
            if let existing = windows[key] {
                existing.focus()
                return
            }
            guard openingDocuments.insert(key).inserted else {
                return
            }
            defer { openingDocuments.remove(key) }
            tempWorkingCopies[key] = Self.historyWorkingRoot(for: standardized)
            let snapshot = await settings.current()
            present(project: project, key: key, name: name, settings: snapshot, recovered: false)
        } catch let error as OCError {
            try? FileManager.default.removeItem(at: Self.historyWorkingRoot(for: url.standardizedFileURL))
            onOpenError?(error)
        } catch {
            try? FileManager.default.removeItem(at: Self.historyWorkingRoot(for: url.standardizedFileURL))
            onOpenError?(OCError(code: .projectCorrupt, details: ["url": url.lastPathComponent]))
        }
    }

    static func isHistoryWorkingCopy(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0.hasPrefix("history-open-") }
    }

    private static func historyWorkingRoot(for url: URL) -> URL {
        let parent = url.deletingLastPathComponent()
        return parent.lastPathComponent.hasPrefix("history-open-") ? parent : url
    }
}
