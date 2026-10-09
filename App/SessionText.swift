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
        do {
            let grabbed = try await coordinator.grabAreaLive(
                rectAppKit: region, options: captureOptions(snapshot: snapshot),
                excludingWindowIDs: overlayWindowIDs())
            try await recognizeAndPresent(image: grabbed.image, snapshot: snapshot)
        } catch let ocError as OCError {
            abort(with: ocError)
            return
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            abort(with: OCError(code: .captureFailed, recovery: .retry))
            return
        }
        phase = .idle
    }

    func textFromFile() async {
        guard !isBusy else {
            noteBusy()
            return
        }
        phase = .capturing
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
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
                onClose: { [weak self, weak panel] in
                    panel?.dismiss()
                    if self?.textResultPanel === panel {
                        self?.textResultPanel = nil
                    }
                }),
            size: NSSize(width: 400, height: 420),
            title: OCOverlayStrings.textResultTitle)
        do {
            // Vision requests block the calling thread: run them
            // detached and rejoin here for presentation.
            let recognized = try await Task.detached(priority: .userInitiated) {
                try await VisionTextRecognizer().recognize(image)
            }.value
            let barcodes =
                (try? await Task.detached(priority: .userInitiated) {
                    try await VisionBarcodeRecognizer().recognize(image)
                }.value) ?? []
            let text = recognized.fullText(keepLineBreaks: snapshot.ocrKeepLineBreaks)
            model.text = text
            model.qrPayloads = barcodes.map(\.payload)
            if snapshot.ocrLinkDetection {
                model.links = LinkDetector.detect(in: text).map {
                    TextResultLink(title: $0.url.absoluteString, url: $0.url)
                }
            }
            model.isRecognizing = false
        } catch {
            panel.dismiss()
            textResultPanel = nil
            throw error
        }
        // Capture Text copies to the clipboard: the invocation is the
        // explicit user action, and the panel keeps the text visible
        // for review, links, and codes. A user who closed the panel
        // while recognition ran owns their clipboard again — do not
        // clobber it after the fact.
        if !model.text.isEmpty, textResultPanel === panel {
            clipboard.copyText(model.text)
            toastNearQAO(OCOverlayStrings.copied)
        }
        if snapshot.soundsEnabled {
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
