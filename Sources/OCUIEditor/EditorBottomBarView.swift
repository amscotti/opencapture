import AppKit
import OCDesign
import SwiftUI

/// Editor bottom bar: zoom controls, Drag me, Copy, Export, Share
/// (when available), always-on-top, and Done. Copy/export keep the
/// window open; closing is explicit.
public struct EditorBottomBarView: View {
    @Bindable var model: EditorModel
    var onFit: () -> Void

    public init(model: EditorModel, onFit: @escaping () -> Void) {
        self.model = model
        self.onFit = onFit
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingM) {
            zoomControls
            if model.proxyPolicy.isScaled {
                Text(EditorStrings.previewScaled)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                    .help(EditorStrings.previewScaled)
            }
            Spacer()
            dragMeButton
            actionButtons
            Toggle(isOn: $model.alwaysOnTop) {
                Label(EditorStrings.alwaysOnTop, systemImage: model.alwaysOnTop ? "pin.fill" : "pin")
            }
            .toggleStyle(.button)
            .controlSize(.regular)
            .tint(model.alwaysOnTop ? OCDesignTokens.Color.accentPrimary : nil)
            .help(EditorStrings.alwaysOnTop)
            doneButton
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
    }

    /// Done is the window's default action — except during crop,
    /// when Return belongs to the crop bar's Apply. Two default
    /// actions must never coexist.
    private var doneButton: some View {
        Group {
            if model.cropSession != nil {
                Button(EditorStrings.done) {
                    model.exits.requestClose()
                }
            } else {
                Button(EditorStrings.done) {
                    model.exits.requestClose()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Button {
                model.setZoom(model.zoom / 1.25)
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(EditorStrings.zoomOut)
            .help(EditorStrings.zoomOut)
            Text("\(Int((model.zoom * 100).rounded()))%")
                .font(OCDesignTokens.Font.readout)
                .frame(minWidth: 52)
            Button {
                model.setZoom(model.zoom * 1.25)
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(EditorStrings.zoomIn)
            .help(EditorStrings.zoomIn)
            Button(EditorStrings.zoomFit) {
                onFit()
            }
            .buttonStyle(.link)
        }
    }

    /// Drag-out handle, also a keyboard-reachable button: activating
    /// it copies, dragging it exports a file to the target app.
    private var dragMeButton: some View {
        Button {
            if model.copySmart() {
                model.toastCenter.show(EditorStrings.copiedNotice)
            }
        } label: {
            Text(EditorStrings.dragMe)
                .font(OCDesignTokens.Font.callout)
                .foregroundStyle(OCDesignTokens.Color.accentPrimary)
                .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
                .padding(.vertical, OCDesignTokens.Geometry.paddingS)
                .background(
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                        .strokeBorder(OCDesignTokens.Color.accentPrimary)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(EditorStrings.dragMe)
        .help(EditorStrings.dragMe)
        .onDrag {
            // ⌥-drag invokes Pin once pins ship; until then the
            // hook falls through to a normal external drag.
            if NSEvent.modifierFlags.contains(.option), let pin = model.exits.onPinRequest {
                pin()
                return NSItemProvider(object: model.documentName as NSString)
            }
            if let url = model.exits.dragFileURL() {
                if let provider = NSItemProvider(contentsOf: url) {
                    return provider
                }
            }
            return NSItemProvider(object: model.documentName as NSString)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            // No key equivalent here: ⌘C routes through the Edit menu
            // to the canvas responder, which smart-copies.
            Button(EditorStrings.copy) {
                if model.copySmart() {
                    model.toastCenter.show(EditorStrings.copiedNotice)
                }
            }
            Button(EditorStrings.exportImage) {
                model.exits.onExportImage()
            }
            if model.exits.onShare != nil {
                Button(EditorStrings.share) {
                    model.exits.onShare?()
                }
            }
        }
    }
}
