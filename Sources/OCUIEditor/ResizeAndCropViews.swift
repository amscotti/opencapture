import OCDesign
import SwiftUI

/// Resize sheet: exact pixel dimensions plus the Retina-to-1x halve.
/// Scaling applies the single resize policy (base, objects, masks,
/// background geometry) through one undoable command.
public struct ResizeSheetView: View {
    @Bindable var model: EditorModel
    @Binding var isPresented: Bool
    @State private var widthText: String
    @State private var heightText: String
    @State private var lastEditedField: ResizeField = .width

    private enum ResizeField {
        case width
        case height
    }

    public init(model: EditorModel, isPresented: Binding<Bool>) {
        self.model = model
        self._isPresented = isPresented
        let size = model.document.baseSize
        self._widthText = State(initialValue: String(Int(size.width)))
        self._heightText = State(initialValue: String(Int(size.height)))
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingM) {
            Text(EditorStrings.resizeTitle)
                .font(OCDesignTokens.Font.headline)
            HStack {
                Text(EditorStrings.resizeWidth)
                TextField(EditorStrings.resizeWidth, text: $widthText)
                    .onChange(of: widthText) { _, newValue in
                        lastEditedField = .width
                        syncHeight(fromWidth: newValue)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)
                Text(EditorStrings.resizeHeight)
                TextField(EditorStrings.resizeHeight, text: $heightText)
                    .onChange(of: heightText) { _, newValue in
                        lastEditedField = .height
                        syncWidth(fromHeight: newValue)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)
            }
            Text(currentDimensions)
                .font(OCDesignTokens.Font.readout)
                .foregroundStyle(.secondary)
            Button(EditorStrings.resizeHalf) {
                let size = model.document.baseSize
                lastEditedField = .width
                widthText = String(Int((size.width / 2).rounded()))
                heightText = String(Int((size.height / 2).rounded()))
            }
            HStack {
                Button(EditorStrings.inspectorCancel) {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(EditorStrings.resizeApply) {
                    apply()
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(targetSize == nil)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(width: 360)
    }

    private var currentDimensions: String {
        let size = model.document.baseSize
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    private var targetSize: CGSize? {
        guard
            let width = Int(widthText), width >= 1,
            let height = Int(heightText), height >= 1
        else {
            return nil
        }
        // Uniform factor from the field the user edited last; pixels
        // stay square and a height-only edit is honored, not ignored.
        let base = model.document.baseSize
        guard base.width >= 1, base.height >= 1 else {
            return nil
        }
        let factor =
            lastEditedField == .height
            ? Double(height) / base.height : Double(width) / base.width
        return CGSize(
            width: (base.width * factor).rounded(), height: (base.height * factor).rounded())
    }

    private func syncHeight(fromWidth text: String) {
        guard let width = Int(text), width >= 1 else { return }
        let base = model.document.baseSize
        guard base.width >= 1, base.height >= 1 else { return }
        let synced = String(Int((base.height * Double(width) / base.width).rounded()))
        if heightText != synced, lastEditedField == .width {
            heightText = synced
        }
    }

    private func syncWidth(fromHeight text: String) {
        guard let height = Int(text), height >= 1 else { return }
        let base = model.document.baseSize
        guard base.width >= 1, base.height >= 1 else { return }
        let synced = String(Int((base.width * Double(height) / base.height).rounded()))
        if widthText != synced, lastEditedField == .height {
            widthText = synced
        }
    }

    private func apply() {
        guard let targetSize else {
            return
        }
        model.resizeDocument(to: targetSize)
    }
}

/// Crop confirmation bar with aspect choices and the live dimension
/// readout. Shown while a crop session is active.
public struct CropBarView: View {
    @Bindable var model: EditorModel

    public init(model: EditorModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingM) {
            Picker(EditorStrings.cropAspect, selection: aspectBinding) {
                Text(EditorStrings.cropFree).tag(CropAspect.free)
                Text("1:1").tag(CropAspect.square)
                Text("16:9").tag(CropAspect.wide16x9)
                Text("9:16").tag(CropAspect.tall9x16)
                Text("4:3").tag(CropAspect.classic4x3)
                Text("3:4").tag(CropAspect.classic3x4)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            if let session = model.cropSession {
                Text(dimensions(session.rect))
                    .font(OCDesignTokens.Font.readout)
            }
            Spacer()
            Button(EditorStrings.cropCancel) {
                model.cancelCrop()
            }
            .keyboardShortcut(.cancelAction)
            Button(EditorStrings.cropApply) {
                model.commitCrop()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .tint(OCDesignTokens.Color.accentPrimary)
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
    }

    private var aspectBinding: Binding<CropAspect> {
        Binding(
            get: { model.cropSession?.aspect ?? .free },
            set: { aspect in
                guard var session = model.cropSession else {
                    return
                }
                session.aspect = aspect
                session.rect = CropSession.constrain(
                    session.rect, to: aspect, anchor: session.rect.origin)
                model.cropSession = session
                model.updateCrop(rect: session.rect)
            })
    }

    private func dimensions(_ rect: CGRect) -> String {
        "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
    }
}
