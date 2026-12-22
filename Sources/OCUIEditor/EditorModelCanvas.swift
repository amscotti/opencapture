import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCSettings

/// Canvas operations: crop, resize, reorient, background,
/// presets, palette, and zoom.
extension EditorModel {
    // MARK: - Crop, resize, reorient

    public func beginCrop() {
        tool = .crop
        cropSession = CropSession(rect: document.canvas.cropRect.cgRect)
    }

    public func updateCrop(rect: CGRect) {
        cropSession?.rect = rect.standardized
    }

    public func commitCrop() {
        guard let session = cropSession else {
            return
        }
        cropSession = nil
        tool = .select
        if let command = DocumentEdits.crop(document, to: session.rect) {
            perform(command)
        }
    }

    public func cancelCrop() {
        cropSession = nil
        tool = .select
    }

    public func resizeDocument(to size: CGSize) {
        if let command = DocumentEdits.resize(document, to: size) {
            perform(command)
        } else {
            presentedError = ErrorPresentation.present(OCError(code: .annotationInvalid))
        }
    }

    public func rotate(clockwise: Bool) {
        if let command = DocumentEdits.reorient(document, clockwise ? .rotate90CW : .rotate90CCW) {
            perform(command)
        }
    }

    public func flip(horizontal: Bool) {
        if let command = DocumentEdits.reorient(document, horizontal ? .flipHorizontal : .flipVertical) {
            perform(command)
        }
    }

    // MARK: - Background

    public var backgroundStyle: BackgroundStyle? {
        document.background.style
    }

    public func setBackground(_ background: BackgroundState, coalesceKey: String? = nil) {
        perform(SetBackgroundCommand(before: document.background, after: background, coalesceKey: coalesceKey))
    }

    public func removeBackground() {
        setBackground(.none)
    }

    /// Registers a custom background image asset and uses it as the
    /// background fill. The asset lives in the document so projects
    /// stay self-contained.
    public func addBackgroundCustomImage(asset: CGImage) {
        guard document.imageAssets.count + 2 < ProjectPackageLayout.maxAssetCount else {
            presentedError = ErrorPresentation.present(
                OCError(
                    code: .projectCorrupt,
                    details: ["reason": "too-many-assets", "limit": String(ProjectPackageLayout.maxAssetCount)]))
            return
        }
        var counter = document.imageAssets.count + 1
        var name = "assets/background-\(counter).png"
        while document.imageAssets[name] != nil {
            counter += 1
            name = "assets/background-\(counter).png"
        }
        registerAsset(name: name, image: asset)
        updateBackgroundStyle { $0.fill = .customImage(assetName: name) }
    }

    public func updateBackgroundStyle(
        coalesceKey: String? = nil, _ mutate: (inout BackgroundStyle) -> Void
    ) {
        var style = document.background.style ?? BackgroundStyle()
        mutate(&style)
        setBackground(.styled(style), coalesceKey: coalesceKey)
    }

    public func applyBackgroundPreset(_ row: BackgroundPresetRow) {
        setBackground(.styled(row.style))
    }

    /// Applies the Settings-configured default design (BGT-01). An
    /// unknown design ID (stale preference) keeps the current style.
    public func applyDefaultBackgroundDesign() {
        guard BackgroundLibrary.allDesigns.contains(where: { $0.id == defaultBackgroundDesignID }) else {
            return
        }
        updateBackgroundStyle { $0.fill = .library(designID: defaultBackgroundDesignID) }
    }

    /// Applies Auto Balance: centers the visible content optically and
    /// adopts the suggested padding.
    public func autoBalanceBackground() {
        // Measure the content without the current background: a styled
        // background makes every pixel opaque, so balancing the
        // composed canvas would inflate padding on every repeat press.
        guard let content = AnnotationRenderer.renderContent(document) else {
            return
        }
        let opaque =
            OpaqueBounds.of(image: content)
            ?? CGRect(
                origin: .zero, size: CGSize(width: content.width, height: content.height))
        let contentSize = CGSize(width: content.width, height: content.height)
        let style = AutoBalance.balancedStyle(
            document.background.style ?? BackgroundStyle(), opaqueBounds: opaque, contentSize: contentSize)
        setBackground(.styled(style))
        toastCenter.show(EditorStrings.autoBalanceApplied)
    }

    // MARK: - Presets and palette

    public func saveStylePreset(name: String) {
        let preset = AnnotationStylePreset(
            tool: tool.rawValue, color: strokeColor, lineWidth: lineWidth, fontSize: fontSize,
            arrowStyle: arrowStyle, textStyle: textStyle, counterStyle: counterStyle)
        do {
            let envelope = try AnnotationStylePresets.envelope(name: name, preset: preset)
            exits.updateSettings? { $0.annotationPresets.append(envelope) }
            if let row = StylePresetRow(envelope: envelope) {
                stylePresetRows.append(row)
            }
            toastCenter.show(EditorStrings.presetSaved)
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .internalInvariant))
        }
    }

    /// Applies a saved style preset: switches to its tool, adopts its
    /// styles, and restyles the current selection when non-empty.
    public func applyStylePreset(_ row: StylePresetRow) {
        let preset = row.preset
        if let presetTool = EditorToolID(rawValue: preset.tool) {
            tool = presetTool
        }
        var changes: [AnnotationStyleChange] = []
        if let arrowStyle = preset.arrowStyle { changes.append(.arrowStyle(arrowStyle)) }
        if let textStyle = preset.textStyle { changes.append(.textStyle(textStyle)) }
        if let counterStyle = preset.counterStyle { changes.append(.counterStyle(counterStyle)) }
        changes += [.color(preset.color), .strokeWidth(preset.lineWidth), .fontSize(preset.fontSize)]
        applyStyleChanges(changes)
    }

    public func saveBackgroundPreset(name: String) {
        guard let style = document.background.style else {
            return
        }
        if case .customImage = style.fill {
            return
        }
        do {
            let envelope = try BackgroundPresets.envelope(name: name, style: style)
            exits.updateSettings? { $0.backgroundPresets.append(envelope) }
            if let row = BackgroundPresetRow(envelope: envelope) {
                backgroundPresetRows.append(row)
            }
            toastCenter.show(EditorStrings.presetSaved)
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .internalInvariant))
        }
    }

    public func addCurrentColorToPalette() {
        let stored = StoredColor(
            red: strokeColor.red, green: strokeColor.green,
            blue: strokeColor.blue, alpha: strokeColor.alpha)
        palette.append(stored)
        exits.updateSettings? { $0.paletteColors.append(stored) }
    }

    // MARK: - Zoom

    public func setZoom(_ zoom: Double) {
        self.zoom = min(max(zoom, 0.1), 32)
    }

    public func zoomToFit(viewSize: CGSize) {
        let size = backgroundLayout.canvasSize
        guard size.width > 0, size.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return
        }
        let targetScale = min(viewSize.width / size.width, viewSize.height / size.height)
        setZoom(targetScale / max(proxyPolicy.scale, 0.001))
    }
}

/// One saved style preset for the inspector picker. Bad envelopes
/// decode to nil so one corrupt preset never breaks its neighbors.
public struct StylePresetRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var preset: AnnotationStylePreset

    public init(id: String, name: String, preset: AnnotationStylePreset) {
        self.id = id
        self.name = name
        self.preset = preset
    }

    public init?(envelope: PresetEnvelope) {
        guard let preset = AnnotationStylePresets.decode(envelope) else {
            return nil
        }
        self.init(
            id: "\(envelope.name)-\(envelope.createdAt.timeIntervalSince1970)",
            name: envelope.name, preset: preset)
    }

    public static func rows(from envelopes: [PresetEnvelope]) -> [StylePresetRow] {
        envelopes.compactMap(StylePresetRow.init(envelope:))
    }
}
