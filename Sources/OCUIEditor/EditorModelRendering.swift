import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCExport

extension EditorModel {
    /// Keeps the text frame and backdrop in layout while its native field
    /// draws the draft, avoiding old glyphs underneath newly typed text.
    var displayDocument: AnnotationDocument {
        var copy = document
        if let id = editingTextID, let index = copy.indexOfObject(id: id),
            case .text(_, var payload) = copy.objects[index]
        {
            payload.text = ""
            copy.objects[index] = .text(id: id, object: payload)
        }
        return copy
    }

    func finishTextEditing() {
        if let id = editingTextID { commitText(id: id, text: editingText) }
    }

    /// Coalesces pointer-event rendering while preserving a synchronous
    /// final revision for document output (ANN-01/20).
    func scheduleRender() {
        if !gestureActive {
            render()
            renderScheduled = false
            return
        }
        guard !renderScheduled else {
            return
        }
        renderScheduled = true
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            self.renderScheduled = false
            self.render()
        }
    }

    /// Re-renders the cached canvas image when the document changed,
    /// reusing the static content raster across background edits and the
    /// static background layer across object drags.
    public func render() {
        guard document.revision != renderedRevision || editingTextID != renderedEditingTextID || renderedImage == nil
        else {
            return
        }
        let contentDoc = displayDocument
        let content = resolveContentRaster(contentDoc)
        if let content, case .styled(let style) = contentDoc.background {
            renderedImage = composeStyledRender(content: content, style: style, document: contentDoc)
        } else {
            cachedBackgroundLayer = nil
            cachedBackgroundKey = nil
            renderedImage = content
        }
        renderedRevision = document.revision
        renderedEditingTextID = editingTextID
        updateDisplayProxy()
    }

    private func resolveContentRaster(_ contentDoc: AnnotationDocument) -> CGImage? {
        let snapshot = ContentRenderSnapshot(contentDoc, editingTextID: editingTextID)
        if let existing = cachedContentImage, cachedContentSnapshot == snapshot {
            return existing
        }
        let content = AnnotationRenderer.renderContent(contentDoc)
        cachedContentImage = content
        cachedContentSnapshot = snapshot
        return content
    }

    private func composeStyledRender(
        content: CGImage, style: BackgroundStyle, document: AnnotationDocument
    ) -> CGImage? {
        let contentSize = CGSize(width: content.width, height: content.height)
        let layout = BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        let canvasSize = CGSize(
            width: Int(layout.canvasSize.width.rounded(.up)),
            height: Int(layout.canvasSize.height.rounded(.up)))
        let assetID: ObjectIdentifier?
        if case .customImage(let assetName) = style.fill,
            let asset = document.imageAssets[assetName]
        {
            assetID = ObjectIdentifier(asset)
        } else {
            assetID = nil
        }
        let key = BackgroundRenderKey(
            canvasSize: canvasSize,
            fill: style.fill,
            assetID: assetID,
            colorSpaceName: content.colorSpace?.name as String?,
            bitsPerComponent: content.bitsPerComponent)
        let bgLayer: CGImage?
        if let existingLayer = cachedBackgroundLayer, cachedBackgroundKey == key {
            bgLayer = existingLayer
        } else {
            bgLayer = BackgroundRenderer.renderBackgroundLayer(
                canvasSize: canvasSize,
                style: style,
                colorSpace: content.colorSpace,
                bitsPerComponent: content.bitsPerComponent,
                assets: { document.imageAssets[$0] })
            cachedBackgroundLayer = bgLayer
            cachedBackgroundKey = key
        }
        return BackgroundRenderer.compose(
            content: content,
            style: style,
            cachedBackground: bgLayer,
            assets: { document.imageAssets[$0] })
    }

    private func updateDisplayProxy() {
        guard let renderedImage else {
            proxyPolicy = DisplayProxy.Policy(scale: 1)
            displayCGImage = nil
            return
        }
        proxyPolicy = DisplayProxy.policy(
            imageSize: CGSize(
                width: renderedImage.width, height: renderedImage.height))
        if !proxyPolicy.isScaled {
            displayCGImage = renderedImage
            return
        }
        let scaledSize = CGSize(
            width: CGFloat(renderedImage.width) * proxyPolicy.scale,
            height: CGFloat(renderedImage.height) * proxyPolicy.scale)
        displayCGImage = AnnotationRaster.resample(renderedImage, to: scaledSize) ?? renderedImage
    }

    /// The display image, downscaled per the proxy policy for very
    /// large documents. Export always uses the full render.
    public func displayImage() -> NSImage? {
        render()
        guard let image = displayCGImage ?? renderedImage else {
            return nil
        }
        return NSImage(
            cgImage: image,
            size: NSSize(width: image.width, height: image.height))
    }

    func prepareColorCoalescing(key: String) -> String {
        let now = Date()
        if let last = lastColorEditAt[key], now.timeIntervalSince(last) <= 0.45 {
            lastColorEditAt[key] = now
            return key
        }
        stack.breakCoalescing()
        lastColorEditAt[key] = now
        return key
    }

    /// Flattens the exact revision on screen for copy/export/drag. All
    /// three exit paths share this one preparation.
    public func flattenedImage() -> CGImage? {
        finishTextEditing()
        render()
        return renderedImage
    }

    /// Copies the flattened image to the clipboard and keeps the editor
    /// open. Returns false when nothing could be copied.
    @discardableResult
    public func copyImage() -> Bool {
        guard let flattened = flattenedImage() else {
            return false
        }
        do {
            let encoded = try OCExportShim.encodePNG(flattened)
            return clipboard.copyImage(pngData: encoded)
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .clipboardFailed, recovery: .retry))
            return false
        }
    }

    func invalidateRenderCache() {
        cachedContentImage = nil
        cachedContentSnapshot = nil
        cachedBackgroundLayer = nil
        cachedBackgroundKey = nil
        displayCGImage = nil
        renderedRevision = .max
    }

    func refreshTextBoundsIfNeeded() {
        let revision = document.sourceRevision
        guard revision != lastBoundsRevision else {
            return
        }
        lastBoundsRevision = revision
        textBoundsTask?.cancel()
        let base = document.baseImage
        textBoundsTask = Task {
            await textBounds.prune(keeping: revision)
            _ = await textBounds.bounds(for: base, sourceRevision: revision)
        }
    }
}

struct ContentRenderSnapshot: Equatable {
    let baseID: ObjectIdentifier
    let objects: [AnnotationObject]
    let canvas: CanvasState
    let assetIDs: [String: ObjectIdentifier]
    let editingTextID: UUID?

    init(_ document: AnnotationDocument, editingTextID: UUID?) {
        self.baseID = ObjectIdentifier(document.baseImage)
        self.objects = document.objects
        self.canvas = document.canvas
        self.assetIDs = document.imageAssets.mapValues { ObjectIdentifier($0) }
        self.editingTextID = editingTextID
    }
}

struct BackgroundRenderKey: Equatable {
    let canvasSize: CGSize
    let fill: BackgroundFillSpec
    let assetID: ObjectIdentifier?
    let colorSpaceName: String?
    let bitsPerComponent: Int
}

private enum OCExportShim {
    static func encodePNG(_ image: CGImage) throws -> Data {
        try ImageEncoder.encode(image, format: .png, quality: 1).data
    }
}
