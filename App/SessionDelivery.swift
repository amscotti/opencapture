import AppKit
import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCDesign
import OCExport
import OCPlatform
import OCSettings
import OCUIOverlay
import UniformTypeIdentifiers

/// One card's presentation input: capture output plus its prepared
/// file, name, save state, and the settings snapshot in force.
struct QAOPresentation {
    let output: CaptureCoordinator.Output
    let prepared: PreparedImage
    let filename: String
    let savedURL: URL?
    let autoSaved: Bool
    let snapshot: OCSettingsSnapshot
}

/// Naming, output actions, and QAO handling for the live session.
extension SessionController {
    // MARK: - Naming and delivery

    func nameAndDeliver(
        output: CaptureCoordinator.Output, copyRequested: Bool,
        formatOverride: ExportImageFormat? = nil,
        copyOverride: Bool? = nil, saveOverride: Bool? = nil
    ) async throws {
        let snapshot = await settings.current()
        let format = formatOverride ?? snapshot.imageFormat
        guard let filename = await resolveFilename(output: output, snapshot: snapshot, format: format) else {
            // Discard cancels pending output actions; no auto-saved
            // file exists yet because naming resolves first.
            await coordinator.clearFrozen()
            return
        }
        let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
        let (prepared, preparationError) = try await prepareCaptureOutput(
            image: output.image, filename: filename,
            format: format, quality: quality)
        let base = OutputPlan.plan(rules: snapshot.afterCapture)
        // Local URL commands may override save/copy for one direct
        // capture; interactive captures always follow the rules.
        let plan = OutputPlan(
            save: saveOverride ?? base.save,
            copyImage: copyOverride ?? (base.copyImage || copyRequested),
            pin: base.pin, openEditor: base.openEditor)
        var savedURL: URL?
        var saveError = preparationError
        if plan.save, prepared.staged != nil {
            do {
                savedURL = try await savePrepared(
                    prepared, kind: output.kind, filename: filename,
                    folder: snapshot.saveFolderPath, subfolders: snapshot.organizeIntoSubfolders)
            } catch let error as OCError {
                saveError = error
            } catch {
                saveError = OCError(code: .outputFailed, recovery: .chooseDifferentLocation)
            }
        }
        var copySucceeded = false
        if plan.copyImage {
            copySucceeded = copyImageBytes(output.image)
        }
        await completeCaptureDelivery(
            presentation: QAOPresentation(
                output: output, prepared: prepared, filename: filename,
                savedURL: savedURL, autoSaved: savedURL != nil, snapshot: snapshot),
            plan: plan, copySucceeded: copySucceeded, outputError: saveError)
    }

    /// Renders the filename and runs the ask-for-name dialog when
    /// enabled. Returns nil when the capture is discarded.
    private func resolveFilename(
        output: CaptureCoordinator.Output, snapshot: OCSettingsSnapshot, format: ExportImageFormat
    ) async -> String? {
        let allocated = await allocateCounter(template: snapshot.namingTemplate)
        var stem = NamingTemplates.render(
            snapshot.namingTemplate,
            context: NamingContext(
                date: Date(), counter: allocated,
                appName: output.window?.appName ?? frontAppName,
                windowTitle: output.window?.title ?? "",
                customText: snapshot.customNamingText))
        if stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            stem = NamingTemplates.render(NamingTemplates.defaultTemplate, context: NamingContext(counter: allocated))
        }
        if snapshot.askForNameAfterCapture {
            let decision = await askForName(stem: stem)
            switch decision {
            case .proceed(let name):
                stem = name.isEmpty ? stem : name
            case .discard, .cancel:
                return nil
            }
        }
        let suffix2x = snapshot.retinaSuffix2x && snapshot.retinaMode == .native && output.scale.pixelsPerPoint > 1
        return ExportDestination.filename(stem: stem, format: format, retinaSuffix: suffix2x)
    }

    /// Allocates the next counter value, advancing only when the
    /// template actually uses `{counter}`. Serialized through the
    /// settings actor.
    func allocateCounter(template: String) async -> Int {
        let snapshot = await settings.current()
        guard template.contains("{counter}") else {
            return snapshot.counterNext
        }
        do {
            return try await settings.update {
                let allocated = $0.counterNext
                if allocated < Int.max {
                    $0.counterNext = allocated + 1
                }
                return allocated
            }
        } catch {
            // Benign: uniqueURL dedupes on collision, but a stuck
            // counter repeats stems, so the failure is logged.
            OCLog.capture.error("counter advance failed; reusing allocated value")
            return await settings.current().counterNext
        }
    }

    func askForName(stem: String) async -> NamingOutcome {
        // The dialog controller guarantees exactly one result callback.
        await withCheckedContinuation { continuation in
            naming.show(style: .askForName, initialName: stem) { outcome in
                continuation.resume(returning: outcome)
            }
        }
    }

    // MARK: - QAO presentation

    func presentQAO(_ presentation: QAOPresentation) {
        let output = presentation.output
        let thumbnail = makeThumbnail(output.image)
        // When the file was saved, the staged lease moved to its
        // destination; the card keeps the bytes, not the dead lease.
        let cardPrepared =
            presentation.savedURL == nil
            ? presentation.prepared
            : PreparedImage(encoded: presentation.prepared.encoded, filename: presentation.filename)
        let item = QAOItem(
            kind: output.kind, thumbnail: thumbnail, fullImage: output.image,
            pixelSize: CGSize(width: output.image.width, height: output.image.height),
            byteCount: presentation.prepared.encoded.byteCount, filename: presentation.filename,
            prepared: cardPrepared, savedURL: presentation.savedURL, autoSaved: presentation.autoSaved,
            scale: output.scale)
        qaoModel.autoCloseSeconds = presentation.snapshot.qaoAutoCloseSeconds
        qaoModel.insert(item)
        refreshQAO(
            corner: presentation.snapshot.qaoCorner,
            showOnActiveDisplay: presentation.snapshot.qaoShowOnActiveDisplay,
            cardSize: presentation.snapshot.qaoCardSize)
    }

    func makeThumbnail(_ image: CGImage) -> NSImage {
        let target = NSSize(width: 192, height: 128)
        let scale = min(target.width / CGFloat(image.width), target.height / CGFloat(image.height), 1)
        let size = NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        guard let scaled = context.makeImage() else {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        return NSImage(cgImage: scaled, size: size)
    }

    func refreshQAO(corner: QAOCorner, showOnActiveDisplay: Bool, cardSize: QAOCardSize) {
        let active: UInt32? = showOnActiveDisplay ? activeDisplayID() : nil
        qaoController.refresh(
            corner: corner, displays: snapshots.isEmpty ? displays.currentSnapshots() : snapshots,
            activeDisplayID: active, cardWidth: cardSize.panelWidth)
    }

    func refreshQAO() async {
        let snapshot = await settings.current()
        refreshQAO(
            corner: snapshot.qaoCorner, showOnActiveDisplay: snapshot.qaoShowOnActiveDisplay,
            cardSize: snapshot.qaoCardSize)
    }

    private func activeDisplayID() -> UInt32? {
        let mouse = NSEvent.mouseLocation
        let frames = snapshots.isEmpty ? displays.currentSnapshots() : snapshots
        return frames.first { $0.frame.contains(mouse) }?.displayID
    }

    // MARK: - QAO actions

    func handleQAO(action: QAOAction, item: QAOItem?) {
        Task {
            await runQAO(action: action, item: item)
        }
    }

    private func runQAO(action: QAOAction, item: QAOItem?) async {
        do {
            switch action {
            case .copyImage, .copyFile:
                runCopyAction(action, item: item)
            case .save, .saveAs, .saveAll:
                try await runSaveAction(action, item: item)
            case .scale1x, .preview:
                try await runViewAction(action, item: item)
            case .annotate, .pin, .share, .print, .ocr:
                try await runLocalWorkflow(action, item: item)
            case .rotateLeft, .rotateRight, .flipHorizontal, .flipVertical:
                try await applyTransform(action, item: item)
                await refreshQAO()
            case .trash, .reveal:
                runFileAction(action, item: item)
                await refreshQAO()
            case .rename, .close, .closeAll:
                runStackAction(action, item: item)
                await refreshQAO()
            case .playMovie, .trim, .openInStudio:
                runMovieAction(action, item: item)
            }
        } catch let ocError as OCError {
            AlertPresenter.show(ocError)
        } catch {
            AlertPresenter.show(OCError(code: .outputFailed, recovery: .retry))
        }
    }

    private func runLocalWorkflow(_ action: QAOAction, item: QAOItem?) async throws {
        if action == .ocr {
            if let item, !item.isMovie { try await recognizeQAOItem(item) }
        } else {
            runWorkflowQAO(action, item: item)
        }
    }

    private func runCopyAction(_ action: QAOAction, item: QAOItem?) {
        guard let item else {
            return
        }
        switch action {
        case .copyImage:
            do {
                guard copyImageBytes(try item.resolvedImage()) else { return }
            } catch {
                AlertPresenter.show((error as? OCError) ?? OCError(code: .clipboardFailed))
                return
            }
        case .copyFile:
            guard let url = dragFile(for: item) else {
                AlertPresenter.show(OCError(code: .clipboardFailed, recovery: .retry))
                return
            }
            guard clipboard.copyFile(url: url) else {
                AlertPresenter.show(OCError(code: .clipboardFailed, recovery: .retry))
                return
            }
        default:
            return
        }
        toastNearQAO(OCOverlayStrings.copied)
    }

    private func runSaveAction(_ action: QAOAction, item: QAOItem?) async throws {
        switch action {
        case .save:
            guard let item else {
                return
            }
            _ = try await saveItem(item)
            toastNearQAO(OCOverlayStrings.saved)
        case .saveAs:
            guard let item else {
                return
            }
            saveAs(item: item)
        case .saveAll:
            for card in qaoModel.items where card.savedURL == nil {
                _ = try await saveItem(card)
            }
            toastNearQAO(OCOverlayStrings.saved)
        default:
            return
        }
    }

    private func runViewAction(_ action: QAOAction, item: QAOItem?) async throws {
        guard let item else {
            return
        }
        switch action {
        case .scale1x:
            try await scaleTo1x(item: item)
        case .preview:
            let image = try item.resolvedImage()
            qaoController.showPreview(
                image: NSImage(
                    cgImage: image,
                    size: NSSize(width: image.width, height: image.height)),
                title: item.filename)
        default:
            return
        }
    }

    private func runFileAction(_ action: QAOAction, item: QAOItem?) {
        guard let item else {
            return
        }
        switch action {
        case .trash:
            if let url = item.savedURL {
                _ = finder.trash([url])
            }
            qaoModel.close(id: item.id)
        case .reveal:
            guard let url = item.savedURL else {
                return
            }
            finder.reveal([url])
        default:
            return
        }
    }

    /// Editor, pin, share, and print exits: each owns its own
    /// presentation, so no card refresh follows.
    private func runWorkflowQAO(_ action: QAOAction, item: QAOItem?) {
        switch action {
        case .annotate:
            annotate(item: item)
        case .pin:
            pinItem(item)
        case .share:
            shareItem(item)
        case .print:
            printItem(item)
        default:
            return
        }
    }

    private func runStackAction(_ action: QAOAction, item: QAOItem?) {
        switch action {
        case .rename:
            guard let item else {
                return
            }
            rename(item: item)
        case .close:
            guard let item else {
                return
            }
            qaoModel.close(id: item.id)
        case .closeAll:
            qaoModel.closeAll()
        default:
            return
        }
    }

    /// Copies flattened image bytes, alerting on failure. Returns
    /// whether the copy landed, so callers only toast real success.
    @discardableResult
    func copyImageBytes(_ image: CGImage) -> Bool {
        do {
            let png = try pipeline.prepareClipboardBytes(image: image)
            if !clipboard.copyImage(pngData: png.data) {
                AlertPresenter.show(OCError(code: .clipboardFailed, recovery: .retry))
                return false
            }
            return true
        } catch let ocError as OCError {
            AlertPresenter.show(ocError)
            return false
        } catch {
            AlertPresenter.show(OCError(code: .clipboardFailed, recovery: .retry))
            return false
        }
    }

}
