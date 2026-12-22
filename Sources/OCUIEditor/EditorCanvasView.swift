import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCDesign
import OCExport
import OCSettings
import SwiftUI
import UniformTypeIdentifiers

/// The editor canvas: AppKit surface for the rendered image and pointer
/// input, SwiftUI overlays for selection, handles, guides, drafts, crop,
/// and inline text editing — all positioned through one CanvasGeometry.
public struct EditorCanvasView: View {
    @Bindable var model: EditorModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var controller: CanvasController
    @State private var dropHighlight = false
    @State private var gestureZoomBase: Double?

    public init(model: EditorModel) {
        self.model = model
        self._controller = State(initialValue: CanvasController(model: model))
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
            if let fullImage = model.renderedImage,
                let display = model.displayCGImage ?? model.renderedImage
            {
                let geometry = model.canvasGeometry(fullImage: fullImage)
                CanvasSurfaceRepresentable(
                    model: model,
                    controller: activeController,
                    geometry: geometry,
                    image: display
                )
                .frame(width: geometry.displayedSize.width, height: geometry.displayedSize.height)
                CanvasOverlaysView(
                    model: model,
                    controller: activeController,
                    geometry: geometry
                )
                .frame(width: geometry.displayedSize.width, height: geometry.displayedSize.height)
                .allowsHitTesting(false)
            }
        }
    }

    private var activeController: CanvasController {
        if controller.model !== model {
            controller.model = model
        }
        return controller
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
                    let url = URL(dataRepresentation: data, relativeTo: nil)
                else {
                    return
                }
                do {
                    let image = try GuardedImageLoader.loadImage(from: url)
                    Task { @MainActor in
                        self.model.dropImage(image)
                    }
                } catch let error as OCError {
                    Task { @MainActor in
                        self.model.presentedError = ErrorPresentation.present(error)
                    }
                } catch {
                    Task { @MainActor in
                        self.model.presentedError = ErrorPresentation.present(
                            OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"]))
                    }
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
            do {
                try GuardedImageLoader.validateDimensions(width: image.width, height: image.height)
                Task { @MainActor in
                    self.model.dropImage(image)
                }
            } catch let error as OCError {
                Task { @MainActor in
                    self.model.presentedError = ErrorPresentation.present(error)
                }
            } catch {
                Task { @MainActor in
                    self.model.presentedError = ErrorPresentation.present(
                        OCError(code: .projectCorrupt, details: ["reason": "image-dimensions-too-large"]))
                }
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
