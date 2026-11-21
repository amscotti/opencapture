import AppKit
import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCPlatform
import OCSettings
import OCText
import OCUIOverlay
import UniformTypeIdentifiers

/// Text-capture flow for the live session: recognize a region, a file,
/// or the clipboard image, then present text, links, and codes in a
/// result panel. Recognition runs off the main actor; only panel
/// presentation touches the UI.
extension SessionController {
    /// The card's local flattened image can be recognized without screen
    /// capture access; this reuses the progress/results/clipboard policy.
    func recognizeQAOItem(_ item: QAOItem) async throws {
        guard !isBusy else { throw OCError(code: .sessionBusy) }
        phase = .capturing
        defer { phase = .idle }
        let snapshot = await settings.current()
        try await recognizeAndPresent(image: item.resolvedImage(), snapshot: snapshot)
    }

    func runTextCapture(region: CGRect, snapshot: OCSettingsSnapshot) async {
        phase = .capturing
        await coordinator.clearFrozen()
        do {
            let grabbed = try await coordinator.grabAreaLive(
                rectAppKit: region, options: captureOptions(snapshot: snapshot),
                excludingWindowIDs: overlayWindowIDs())
            try await recognizeAndPresent(image: grabbed.image, snapshot: snapshot)
        } catch let ocError as OCError {
            await coordinator.clearFrozen()
            abort(with: ocError)
            return
        } catch is CancellationError {
            await coordinator.clearFrozen()
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            await coordinator.clearFrozen()
            abort(with: OCError(code: .captureFailed, recovery: .retry))
            return
        }
        await coordinator.clearFrozen()
        phase = .idle
    }

    func textFromFile() async {
        guard !isBusy else {
            noteBusy()
            return
        }
        phase = .capturing
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .heif, .tiff, .bmp, .gif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else {
            phase = .idle
            return
        }
        do {
            let snapshot = await settings.current()
            guard let image = Self.loadImage(from: url) else {
                throw OCError(code: .textRecognitionFailed, details: ["reason": "unreadable-file"])
            }
            try await recognizeAndPresent(image: image, snapshot: snapshot)
        } catch let ocError as OCError {
            abort(with: ocError)
            return
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            abort(with: OCError(code: .textRecognitionFailed, details: ["reason": "unreadable-file"]))
            return
        }
        phase = .idle
    }

    /// Recognizes a validated local image URL (URL commands,
    /// history entries). Unlike the picker flow, the URL is given.
    func textFromFileURL(_ url: URL) async {
        guard !isBusy else {
            noteBusy()
            return
        }
        phase = .capturing
        do {
            let snapshot = await settings.current()
            guard let image = Self.loadImage(from: url) else {
                throw OCError(code: .textRecognitionFailed, details: ["reason": "unreadable-file"])
            }
            try await recognizeAndPresent(image: image, snapshot: snapshot)
        } catch let ocError as OCError {
            abort(with: ocError)
            return
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            abort(with: OCError(code: .textRecognitionFailed, details: ["reason": "unreadable-file"]))
            return
        }
        phase = .idle
    }

    func textFromClipboard() async {
        guard !isBusy else {
            noteBusy()
            return
        }
        phase = .capturing
        do {
            let snapshot = await settings.current()
            guard let data = clipboard.imageDataFromClipboard(),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else {
                throw OCError(code: .textRecognitionFailed, details: ["reason": "no-clipboard-image"])
            }
            try await recognizeAndPresent(image: image, snapshot: snapshot)
        } catch let ocError as OCError {
            abort(with: ocError)
            return
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            abort(with: OCError(code: .textRecognitionFailed, details: ["reason": "no-clipboard-image"]))
            return
        }
        phase = .idle
    }

    func recognizeAndPresent(image: CGImage, snapshot: OCSettingsSnapshot) async throws {
        // The panel presents immediately with a progress row (large
        // images take seconds); recognition fills it in.
        let model = TextResultModel(text: "", isRecognizing: true)
        let panel = FloatingPanelController<TextResultView>()
        textResultPanel = panel
        let recognitionTask = Task.detached(priority: .userInitiated) {
            let recognized = try await VisionTextRecognizer().recognize(image)
            let barcodes = (try? await VisionBarcodeRecognizer().recognize(image)) ?? []
            return (recognized, barcodes)
        }
        presentTextResultPanel(panel, model: model, recognitionTask: recognitionTask)
        do {
            let (recognized, barcodes) = try await withTaskCancellationHandler {
                try await recognitionTask.value
            } onCancel: {
                recognitionTask.cancel()
            }
            guard textResultPanel === panel else {
                throw OCError(code: .captureCancelled)
            }
            applyRecognitionResults(
                recognized: recognized, barcodes: barcodes, to: model, snapshot: snapshot)
        } catch is CancellationError {
            dismissTextResultPanel(panel)
            throw OCError(code: .captureCancelled)
        } catch {
            dismissTextResultPanel(panel)
            throw error
        }
        deliverTextResult(panel: panel, text: model.text, soundsEnabled: snapshot.soundsEnabled)
    }

    private func presentTextResultPanel(
        _ panel: FloatingPanelController<TextResultView>,
        model: TextResultModel,
        recognitionTask: Task<(RecognizedText, [DetectedBarcode]), Error>
    ) {
        let closePanel: @MainActor () -> Void = { [weak self, weak panel] in
            recognitionTask.cancel()
            if self?.textResultPanel === panel {
                self?.textResultPanel = nil
            }
        }
        panel.onClose = closePanel
        panel.show(
            content: TextResultView(
                model: model,
                onCopyText: { [weak self] string in
                    _ = self?.clipboard.copyText(string)
                    self?.toastNearQAO(OCOverlayStrings.copied)
                },
                onOpenLink: { url in
                    NSWorkspace.shared.open(url)
                },
                onClose: { [weak panel] in
                    closePanel()
                    panel?.dismiss()
                }),
            size: NSSize(width: 400, height: 420),
            title: OCOverlayStrings.textResultTitle)
    }

    private func applyRecognitionResults(
        recognized: RecognizedText, barcodes: [DetectedBarcode],
        to model: TextResultModel, snapshot: OCSettingsSnapshot
    ) {
        let text = recognized.fullText(keepLineBreaks: snapshot.ocrKeepLineBreaks)
        model.text = text
        model.qrPayloads = barcodes.map(\.payload)
        if snapshot.ocrLinkDetection {
            model.links = LinkDetector.detect(in: text).map {
                TextResultLink(title: $0.url.absoluteString, url: $0.url)
            }
        }
        model.isRecognizing = false
    }

    private func dismissTextResultPanel(_ panel: FloatingPanelController<TextResultView>) {
        panel.dismiss()
        if textResultPanel === panel {
            textResultPanel = nil
        }
    }

    private func deliverTextResult(
        panel: FloatingPanelController<TextResultView>, text: String, soundsEnabled: Bool
    ) {
        // A user who closed the panel while recognition ran owns their
        // clipboard again — do not clobber it after the fact.
        guard textResultPanel === panel else {
            return
        }
        if !text.isEmpty {
            clipboard.copyText(text)
            toastNearQAO(OCOverlayStrings.copied)
        }
        if soundsEnabled {
            sound.playCaptureSound()
        }
    }

    private static func loadImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
