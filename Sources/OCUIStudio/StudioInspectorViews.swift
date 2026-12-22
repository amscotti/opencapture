import OCBackground
import OCCore
import OCDesign
import OCRecording
import OCStudio
import SwiftUI

/// Contextual inspector column: one section per rail item with clean
/// toggle/slider rows. Unavailable controls disable with the reason
/// from `StudioCapabilities` instead of silently doing nothing.
public struct StudioInspectorView: View {
    @Bindable var model: StudioDocumentModel

    public init(model: StudioDocumentModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
                switch model.section {
                case .cursor:
                    CursorInspector(model: model)
                case .clicks:
                    ClicksInspector(model: model)
                case .keys:
                    KeysInspector(model: model)
                case .camera:
                    CameraInspector(model: model)
                case .background:
                    BackgroundInspector(model: model)
                case .zoom:
                    ZoomInspector(model: model)
                case .callouts:
                    CalloutsInspector(model: model)
                case .audio:
                    AudioInspector(model: model)
                }
            }
            .padding(OCDesignTokens.Geometry.paddingM)
        }
    }
}

// MARK: - Shared rows

/// Toggle row bound through the undo stack.
struct StudioToggleRow: View {
    var title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(OCDesignTokens.Font.body)
    }
}

/// Slider row bound through the undo stack (drags coalesce).
struct StudioSliderRow: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var format: (Double) -> String = { String(format: "%.2f", $0) }

    var body: some View {
        let formatted = format(value)
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
            HStack {
                Text(title).font(OCDesignTokens.Font.body)
                Spacer()
                Text(formatted)
                    .font(OCDesignTokens.Font.readout)
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(formatted)
        }
    }
}

/// Disabled-with-reason wrapper for bundle-only controls.
struct StudioAvailability: View {
    var availability: ControlAvailability
    var content: AnyView

    var body: some View {
        switch availability {
        case .available:
            content
        case .unavailable(let reason):
            VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
                content.disabled(true).opacity(0.5)
                Text(reason)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Cursor

struct CursorInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        StudioAvailability(
            availability: model.capabilities.cursorControls,
            content: AnyView(cursorControls))
    }

    private var cursorControls: some View {
        let cursorEnabled = model.document.cursor.mode == .show
        return VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(title: StudioStrings.cursorShow, isOn: cursorShown)
            StudioSliderRow(
                title: StudioStrings.cursorSize,
                value: model.decisionBinding(
                    \.cursor.scale, label: StudioStrings.cursorSize, coalesceKey: "cursor-scale"),
                range: 0.5...4
            )
            .disabled(!cursorEnabled)
            .opacity(cursorEnabled ? 1 : 0.5)
            StudioSliderRow(
                title: StudioStrings.cursorSmooth,
                value: model.decisionBinding(
                    \.cursor.smoothing, label: StudioStrings.cursorSmooth, coalesceKey: "cursor-smoothing"),
                range: 0...1
            )
            .disabled(!cursorEnabled)
            .opacity(cursorEnabled ? 1 : 0.5)
            StudioToggleRow(title: StudioStrings.cursorHighlight, isOn: highlightShown)
                .disabled(!cursorEnabled)
                .opacity(cursorEnabled ? 1 : 0.5)
        }
    }

    private var cursorShown: Binding<Bool> {
        Binding(
            get: { model.document.cursor.mode == .show },
            set: { model.set(\.cursor.mode, to: $0 ? .show : .hide, label: StudioStrings.cursorShow) })
    }

    private var highlightShown: Binding<Bool> {
        Binding(
            get: { model.document.cursor.highlight != nil },
            set: {
                model.set(
                    \.cursor.highlight, to: $0 ? CursorHighlight() : nil,
                    label: StudioStrings.cursorHighlight)
            })
    }
}

// MARK: - Clicks

struct ClicksInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        StudioAvailability(
            availability: model.capabilities.clickControls,
            content: AnyView(clickControls))
    }

    private var clickControls: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(
                title: StudioStrings.clicksShow,
                isOn: model.decisionBinding(\.clicks.enabled, label: StudioStrings.clicksShow))
            StudioSliderRow(
                title: StudioStrings.clicksSize,
                value: model.decisionBinding(
                    \.clicks.style.diameter, label: StudioStrings.clicksSize, coalesceKey: "click-diameter"),
                range: 16...120)
            StudioToggleRow(
                title: StudioStrings.clicksFilled,
                isOn: model.decisionBinding(\.clicks.style.filled, label: StudioStrings.clicksFilled))
            StudioToggleRow(
                title: StudioStrings.clicksAnimated,
                isOn: model.decisionBinding(\.clicks.style.animate, label: StudioStrings.clicksAnimated))
            clickColorRow
        }
    }

    private struct ClickColorPreset {
        let label: String
        let red: Double
        let green: Double
        let blue: Double

        static let all: [ClickColorPreset] = [
            ClickColorPreset(label: "blue", red: 0.18, green: 0.42, blue: 1),
            ClickColorPreset(label: "red", red: 0.9, green: 0.22, blue: 0.2),
            ClickColorPreset(label: "green", red: 0.2, green: 0.7, blue: 0.3),
            ClickColorPreset(label: "white", red: 1, green: 1, blue: 1),
        ]
    }

    private var clickColorRow: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Text(StudioStrings.clicksColor)
            ForEach(ClickColorPreset.all, id: \.label) { preset in
                Button {
                    model.set(
                        \.clicks.style.red, to: preset.red, label: StudioStrings.clicksColor, coalesceKey: "click-color"
                    )
                    model.set(
                        \.clicks.style.green, to: preset.green, label: StudioStrings.clicksColor,
                        coalesceKey: "click-color")
                    model.set(
                        \.clicks.style.blue, to: preset.blue, label: StudioStrings.clicksColor,
                        coalesceKey: "click-color")
                } label: {
                    Circle()
                        .fill(Color(red: preset.red, green: preset.green, blue: preset.blue))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(StudioStrings.clicksColor) \(preset.label)")
            }
        }
    }
}

// MARK: - Keys

struct KeysInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        StudioAvailability(
            availability: model.capabilities.keyControls,
            content: AnyView(keyControls))
    }

    private var keyControls: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(
                title: StudioStrings.keysShow,
                isOn: model.decisionBinding(\.keys.visible, label: StudioStrings.keysShow))
            StudioToggleRow(
                title: StudioStrings.keysShortcutsOnly,
                isOn: model.decisionBinding(\.keys.shortcutsOnly, label: StudioStrings.keysShortcutsOnly))
        }
    }
}

// MARK: - Camera

struct CameraInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        StudioAvailability(
            availability: model.capabilities.cameraControls,
            content: AnyView(cameraControls))
    }

    private var cameraControls: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(title: StudioStrings.cameraShow, isOn: cameraVisible)
            shapePicker
            StudioToggleRow(title: StudioStrings.cameraMirror, isOn: cameraMirrored)
            StudioToggleRow(title: StudioStrings.cameraFullscreen, isOn: cameraFullscreen)
            StudioSliderRow(title: StudioStrings.cameraSize, value: cameraSize, range: 0.08...0.6)
        }
    }

    private func mutateCamera(label: String, coalesceKey: String? = nil, _ mutate: (inout CameraEditDecision) -> Void) {
        var camera = model.document.camera ?? CameraEditDecision()
        mutate(&camera)
        model.set(\.camera, to: camera, label: label, coalesceKey: coalesceKey)
    }

    private var cameraVisible: Binding<Bool> {
        Binding(
            get: { model.document.camera?.visible ?? false },
            set: { visible in mutateCamera(label: StudioStrings.cameraShow) { $0.visible = visible } })
    }

    private var cameraMirrored: Binding<Bool> {
        Binding(
            get: { model.document.camera?.mirrored ?? true },
            set: { mirrored in mutateCamera(label: StudioStrings.cameraMirror) { $0.mirrored = mirrored } })
    }

    private var cameraFullscreen: Binding<Bool> {
        Binding(
            get: { model.document.camera?.fullscreen ?? false },
            set: { fullscreen in
                mutateCamera(label: StudioStrings.cameraFullscreen) { $0.fullscreen = fullscreen }
            })
    }

    private var cameraSize: Binding<Double> {
        Binding(
            get: { model.document.camera?.rect.width ?? 0.22 },
            set: { width in
                mutateCamera(label: StudioStrings.cameraSize, coalesceKey: "camera-size") { camera in
                    let centerX = camera.rect.x + camera.rect.width / 2
                    let centerY = camera.rect.y + camera.rect.height / 2
                    let height = cameraNormalizedHeight(width: width, shape: camera.shape)
                    camera.rect.width = width
                    camera.rect.height = height
                    camera.rect.x = clampAxis(center: centerX, length: width)
                    camera.rect.y = clampAxis(center: centerY, length: height)
                }
            })
    }

    private var shapePicker: some View {
        Picker(
            StudioStrings.cameraShape,
            selection: Binding(
                get: { model.document.camera?.shape ?? .circle },
                set: { shape in
                    mutateCamera(label: StudioStrings.cameraShape) { camera in
                        camera.shape = shape
                        let centerY = camera.rect.y + camera.rect.height / 2
                        let height = cameraNormalizedHeight(width: camera.rect.width, shape: shape)
                        camera.rect.height = height
                        camera.rect.y = clampAxis(center: centerY, length: height)
                    }
                })
        ) {
            Text(StudioStrings.shapeCircle).tag(CameraBubbleShape.circle)
            Text(StudioStrings.shapeSquare).tag(CameraBubbleShape.square)
            Text(StudioStrings.shapeRectangle).tag(CameraBubbleShape.rectangle)
        }
        .pickerStyle(.segmented)
    }

    private func clampAxis(center: Double, length: Double) -> Double {
        min(max(center - length / 2, 0), max(1 - length, 0))
    }

    private func cameraNormalizedHeight(width: Double, shape: CameraBubbleShape) -> Double {
        let sourceAspect = Double(model.document.source.width) / Double(max(model.document.source.height, 1))
        let bubbleAspect = shape == .rectangle ? (16.0 / 9.0) : 1.0
        return min(max(width * sourceAspect / bubbleAspect, 0.01), 1.0)
    }
}
