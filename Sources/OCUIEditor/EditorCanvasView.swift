import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCDesign
import OCSettings
import SwiftUI
import UniformTypeIdentifiers

/// The editor canvas: AppKit surface for the rendered image and pointer
/// input, SwiftUI overlays for selection, handles, guides, drafts, crop,
/// and inline text editing — all positioned through one CanvasGeometry.
public struct EditorCanvasView: View {
    @Bindable var model: EditorModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var controller: CanvasController?
    @State private var dropHighlight = false
    @State private var gestureZoomBase: Double?
    @FocusState private var canvasFocused: Bool

    public init(model: EditorModel) {
        self.model = model
    }

    public var body: some View {
        GeometryReader { container in
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    canvasContent
                }
                .frame(
                    minWidth: container.size.width, minHeight: container.size.height,
                    alignment: .center)
            }
            .background(canvasBackground)
            .focusable()
            .focused($canvasFocused)
            .onAppear { canvasFocused = true }
            .onKeyPress { press in handleKey(press) }
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let base = gestureZoomBase ?? model.zoom
                        gestureZoomBase = base
                        model.setZoom(base * value)
                    }
                    .onEnded { _ in
                        gestureZoomBase = nil
                    }
            )
            .onDrop(of: [.image, .fileURL], isTargeted: $dropHighlight) { providers in
                handleDrop(providers: providers)
            }
            .overlay {
                if dropHighlight {
                    dropTargetOverlay
                }
            }
            .contextMenu {
                contextMenuItems
            }
        }
    }

    private var canvasBackground: some View {
        // Canvas tokens follow the system appearance.
        colorScheme == .dark ? OCDesignTokens.Color.canvasDark : OCDesignTokens.Color.canvasLight
    }

    /// The ANN-14 drop target: an accent frame plus the drop prompt
    /// over the canvas while a drag hovers.
    private var dropTargetOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
                .strokeBorder(OCDesignTokens.Color.accentPrimary, lineWidth: 3)
            Text(EditorStrings.dropImagesHere)
                .font(OCDesignTokens.Font.headline)
                .foregroundStyle(OCDesignTokens.Color.accentPrimary)
                .padding(.horizontal, OCDesignTokens.Geometry.paddingL)
                .padding(.vertical, OCDesignTokens.Geometry.paddingM)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
        }
        .padding(OCDesignTokens.Geometry.paddingM)
    }

    private var canvasContent: some View {
        ZStack(alignment: .topLeading) {
            if let image = model.renderedImage, let geometry = geometry(image: image) {
                CanvasSurfaceRepresentable(
                    model: model,
                    controller: controller(for: model),
                    geometry: geometry,
                    image: image
                )
                .frame(width: geometry.displayedSize.width, height: geometry.displayedSize.height)
                CanvasOverlaysView(
                    model: model,
                    controller: controller(for: model),
                    geometry: geometry
                )
                .frame(width: geometry.displayedSize.width, height: geometry.displayedSize.height)
                .allowsHitTesting(false)
            }
        }
    }

    private func controller(for model: EditorModel) -> CanvasController {
        if let controller {
            return controller
        }
        let created = CanvasController(model: model)
        // Assigned on next update; the representable reads it then.
        Task { @MainActor in self.controller = created }
        return created
    }

    private func geometry(image: CGImage) -> CanvasGeometry? {
        CanvasGeometry(
            extent: model.document.contentExtent,
            imageSize: CGSize(width: image.width, height: image.height),
            proxyScale: model.proxyPolicy.scale,
            zoom: model.zoom,
            imageOrigin: .zero)
    }

    // MARK: - Keyboard (WF-11)

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        // Inline editing owns every key.
        guard model.editingTextID == nil else {
            return .ignored
        }
        let flags = press.modifiers
        let command = flags.contains(.command)
        let control = flags.contains(.control)
        if command, press.characters.lowercased() == "d" {
            model.duplicateSelection()
            return .handled
        }
        // ⌘/⌃ combinations belong to the menu bar (copy/paste/undo).
        guard
            EditorShortcuts.mayHandleKey(
                isEditingText: false, isComposing: false, hasCommandOrControl: command || control
            )
        else {
            return .ignored
        }
        if handleNavigationKey(press) {
            return .handled
        }
        return handleCharacterKey(press)
    }

    /// Delete, arrows, and Return-during-crop. True when handled.
    private func handleNavigationKey(_ press: KeyPress) -> Bool {
        if press.key == .delete || press.key == .deleteForward {
            model.deleteSelection()
            return true
        }
        let step = press.modifiers.contains(.shift) ? 10.0 : 1.0
        if press.key == .leftArrow {
            model.nudgeSelection(deltaX: -step, deltaY: 0)
            return true
        }
        if press.key == .rightArrow {
            model.nudgeSelection(deltaX: step, deltaY: 0)
            return true
        }
        if press.key == .upArrow {
            model.nudgeSelection(deltaX: 0, deltaY: -step)
            return true
        }
        if press.key == .downArrow {
            model.nudgeSelection(deltaX: 0, deltaY: step)
            return true
        }
        if press.key == .return, model.cropSession != nil {
            model.commitCrop()
            return true
        }
        // Tab cycles the object selection (⇧Tab reverses) without
        // leaving the canvas; brackets are the focus-safe fallback.
        if press.key == .tab {
            model.cycleSelection(reverse: press.modifiers.contains(.shift))
            return true
        }
        return false
    }

    /// Single-character tool and size shortcuts.
    private func handleCharacterKey(_ press: KeyPress) -> KeyPress.Result {
        let characters = press.characters
        guard characters.count == 1 else {
            return .ignored
        }
        if let tool = EditorShortcuts.tool(for: characters) {
            if tool == .crop {
                model.beginCrop()
            } else {
                model.tool = tool
            }
            return .handled
        }
        if model.applySizeShortcut(characters) {
            return .handled
        }
        if characters == "[" {
            model.cycleSelection(reverse: true)
            return .handled
        }
        if characters == "]" {
            model.cycleSelection(reverse: false)
            return .handled
        }
        return .ignored
    }

    // MARK: - Drop (combine images)

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            accepted = true
            loadDroppedImage(from: provider)
        }
        return accepted
    }

    private func loadDroppedImage(from provider: NSItemProvider) {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard
                    let data = item as? Data,
                    let url = URL(dataRepresentation: data, relativeTo: nil),
                    let imageData = try? Data(contentsOf: url),
                    let image = AnnotationRaster.image(from: imageData)
                else {
                    return
                }
                Task { @MainActor in
                    self.model.dropImage(image)
                }
            }
            return
        }
        provider.loadObject(ofClass: NSImage.self) { object, _ in
            guard
                let nsImage = object as? NSImage,
                let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else {
                return
            }
            Task { @MainActor in
                self.model.dropImage(image)
            }
        }
    }

    // MARK: - Context menu

    private var contextMenuItems: some View {
        Group {
            Button(EditorStrings.inspectorBringFront) {
                model.moveSelectionZ(.front)
            }
            Button(EditorStrings.inspectorSendBack) {
                model.moveSelectionZ(.back)
            }
            Divider()
            Button(EditorStrings.copy) {
                model.copySmart()
            }
        }
    }
}
