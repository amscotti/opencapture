import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCPlatform
import OCSettings
import OCUIOverlay

/// Pin fleet, share, print, and overlay-hide flows for the live
/// session. The composition root injects the pin manager; content
/// actions resolve pin assets here while the manager owns window
/// mechanics.
extension SessionController {
    // MARK: - Pins (PIN-01…07)

    /// Pins a flattened image in a new floating window.
    func pinImage(_ image: CGImage, name: String) async {
        guard let manager = pinManager else {
            return
        }
        guard let png = Self.pngData(image) else {
            AlertPresenter.show(OCError(code: .pinFailed))
            return
        }
        do {
            _ = try await manager.pin(
                pngData: png, name: name, pixelWidth: image.width, pixelHeight: image.height)
            toastNearQAO(OCOverlayStrings.pin)
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .pinFailed))
        }
    }

    func pinItem(_ item: QAOItem?) {
        guard let item else {
            return
        }
        let name = URL(fileURLWithPath: item.filename).deletingPathExtension().lastPathComponent
        Task {
            do {
                await pinImage(try item.resolvedImage(), name: name)
            } catch {
                AlertPresenter.show((error as? OCError) ?? OCError(code: .pinFailed))
            }
        }
    }

    /// Pins an image file (menu-bar drop, URL command, Services).
    func pinFile(_ url: URL) async {
        guard SupportedMediaTypes.isImageFile(url),
            let data = try? Data(contentsOf: url),
            let image = Self.decodeImage(data)
        else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        await pinImage(image, name: url.deletingPathExtension().lastPathComponent)
    }

    /// Content actions from the pin fleet. Mechanics (close/lock) never
    /// reach here; the manager owns them.
    func pinAction(id: UUID, action: PinAction) async {
        guard let manager = pinManager else {
            return
        }
        switch action {
        case .copy:
            await pinActionCopy(manager: manager, id: id)
        case .saveAs:
            await pinActionSaveAs(manager: manager, id: id)
        case .annotate:
            await pinActionAnnotate(manager: manager, id: id)
        case .ocr:
            await pinActionOCR(manager: manager, id: id)
        case .close, .toggleLock:
            break
        }
    }

    private func pinActionCopy(manager: PinManager, id: UUID) async {
        guard let (_, image) = await pinAsset(manager: manager, id: id) else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        if copyImageBytes(image) {
            toastNearQAO(OCOverlayStrings.copied)
        }
    }

    private func pinActionSaveAs(manager: PinManager, id: UUID) async {
        guard let (data, _) = await pinAsset(manager: manager, id: id) else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        savePinData(data, name: manager.record(id: id)?.displayName ?? "pin")
    }

    private func pinActionAnnotate(manager: PinManager, id: UUID) async {
        guard let (_, image) = await pinAsset(manager: manager, id: id) else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        onAnnotateHistoryImage?(image, manager.record(id: id)?.displayName ?? "pin")
    }

    private func pinActionOCR(manager: PinManager, id: UUID) async {
        guard let (_, image) = await pinAsset(manager: manager, id: id) else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        do {
            try await recognizeAndPresent(image: image, snapshot: await settings.current())
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .textRecognitionFailed))
        }
    }

    /// Resolves a pin's persisted bytes plus a decoded image, or nil
    /// when the asset is missing or undecodable.
    private func pinAsset(manager: PinManager, id: UUID) async -> (Data, CGImage)? {
        guard let data = await manager.imageData(id: id),
            let image = Self.decodeImage(data)
        else {
            return nil
        }
        return (data, image)
    }

    private func savePinData(_ data: Data, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(name).png"
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            toastNearQAO(OCOverlayStrings.saved)
        } catch {
            AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
        }
    }

    // MARK: - Share, print, hide

    /// Shares a card's prepared flattened file through the system
    /// picker. The shared bytes are the staged prepared output — never
    /// a pristine source.
    func shareItem(_ item: QAOItem?) {
        guard let item,
            let url = dragFile(for: item),
            let view = qaoController.anchorView
        else {
            AlertPresenter.show(OCError(code: .shareFailed, recovery: .retry))
            return
        }
        if !ShareService().showFile(url, from: view) {
            AlertPresenter.show(OCError(code: .shareFailed, recovery: .retry))
        }
    }

    func printItem(_ item: QAOItem?) {
        guard let item else {
            return
        }
        do {
            try PrintService.print(image: item.resolvedImage(), title: item.filename)
        } catch let error as OCError {
            AlertPresenter.show(error)
        } catch {
            AlertPresenter.show(OCError(code: .printFailed))
        }
    }

    /// Toggles the temporarily-hidden state for every overlay (QAO-09).
    func toggleOverlaysHidden() async {
        qaoController.setOverlaysHidden(!qaoModel.overlaysHidden)
        await refreshQAO()
    }

    // MARK: - Drag files and leases

    /// A real file URL for drag-out and copy-file: the saved file when
    /// one exists, else a managed Temp copy of the staged bytes.
    func dragFile(for item: QAOItem) -> URL? {
        if let saved = item.savedURL, FileManager.default.fileExists(atPath: saved.path) {
            return saved
        }
        if let tracked = dragFiles[item.id], FileManager.default.fileExists(atPath: tracked.path) {
            return tracked
        }
        guard let staged = item.prepared.staged,
            FileManager.default.fileExists(atPath: staged.fileURL.path)
        else {
            if let source = item.movie?.transientFileURL, FileManager.default.fileExists(atPath: source.path) {
                return source
            }
            return nil
        }
        let temp = staged.fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let url = ExportDestination.uniqueURL(in: temp, filename: item.filename)
        do {
            try FileManager.default.copyItem(at: staged.fileURL, to: url)
        } catch {
            return nil
        }
        dragFiles[item.id] = url
        return url
    }

    func release(item: QAOItem) {
        removeDragFile(for: item.id)
        let prepared = item.prepared
        let transient = item.movie?.transientFileURL
        let saved = item.savedURL
        qaoModel.afterDragTransfers(for: item.id) { [pipeline] in
            Task { await pipeline.discard(prepared) }
            if let transient, transient != saved { try? FileManager.default.removeItem(at: transient) }
        }
    }

    func removeDragFile(for id: UUID) {
        if let url = dragFiles.removeValue(forKey: id) {
            qaoModel.afterDragTransfers(for: id) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
