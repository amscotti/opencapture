import AppKit
import OCBackground
import OCDesign
import SwiftUI

struct BackgroundInspector: View {
    @Bindable var model: StudioDocumentModel
    @State private var solidColor = Color.blue

    private enum FillKind: String, CaseIterable, Identifiable {
        case library
        case color
        case image
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(title: StudioStrings.backgroundNone, isOn: backgroundNone)
            if let style = model.document.background.style {
                Picker(StudioStrings.backgroundFill, selection: fillKindBinding) {
                    Text(StudioStrings.backgroundFillLibrary).tag(FillKind.library)
                    Text(StudioStrings.backgroundFillColor).tag(FillKind.color)
                    Text(StudioStrings.backgroundFillImage).tag(FillKind.image)
                }
                .onAppear { syncSolidColor(style) }
                .onChange(of: model.document.background.style) { _, next in
                    if let next {
                        syncSolidColor(next)
                    }
                }
                if case .color = style.fill {
                    ColorPicker(StudioStrings.backgroundColor, selection: solidColorBinding, supportsOpacity: false)
                }
                if case .customImage = style.fill {
                    Button(StudioStrings.backgroundChooseImage) {
                        chooseCustomImage()
                    }
                }
                StudioSliderRow(
                    title: StudioStrings.backgroundPadding,
                    value: styleBinding(
                        \.padding, fallback: 48, label: StudioStrings.backgroundPadding, key: "bg-padding"),
                    range: 0...160,
                    format: { "\(Int($0.rounded())) pt" })
                StudioSliderRow(
                    title: StudioStrings.backgroundCornerRadius,
                    value: styleBinding(
                        \.contentCornerRadius, fallback: 12, label: StudioStrings.backgroundCornerRadius,
                        key: "bg-radius"),
                    range: 0...48,
                    format: { "\(Int($0.rounded())) pt" })
                StudioSliderRow(
                    title: StudioStrings.backgroundShadow,
                    value: styleBinding(
                        \.shadowOpacity, fallback: 0.35, label: StudioStrings.backgroundShadow, key: "bg-shadow"),
                    range: 0...1,
                    format: { "\(Int(($0 * 100).rounded()))%" })
            }
        }
    }

    private var backgroundNone: Binding<Bool> {
        Binding(
            get: { model.document.background.style == nil },
            set: {
                model.set(
                    \.background.style, to: $0 ? nil : StudioBackgroundInspector.defaultStyle(),
                    label: StudioStrings.backgroundNone)
            })
    }

    private var fillKindBinding: Binding<FillKind> {
        Binding(
            get: {
                switch model.document.background.style?.fill {
                case .color: return .color
                case .customImage: return .image
                default: return .library
                }
            },
            set: { kind in
                var style = model.document.background.style ?? StudioBackgroundInspector.defaultStyle()
                switch kind {
                case .library:
                    style.fill = .library(designID: "linear-dusk")
                    model.set(\.background.style, to: style, label: StudioStrings.backgroundFill)
                case .color:
                    let resolved = NSColor(solidColor).usingColorSpace(.sRGB)
                    style.fill = .color(
                        red: Double(resolved?.redComponent ?? 0.2),
                        green: Double(resolved?.greenComponent ?? 0.3),
                        blue: Double(resolved?.blueComponent ?? 0.6),
                        alpha: 1)
                    model.set(\.background.style, to: style, label: StudioStrings.backgroundFill)
                case .image:
                    if case .customImage = style.fill {
                        return
                    }
                    chooseCustomImage()
                }
            })
    }

    private var solidColorBinding: Binding<Color> {
        Binding(
            get: { solidColor },
            set: { value in
                solidColor = value
                guard let resolved = NSColor(value).usingColorSpace(.sRGB) else { return }
                var style = model.document.background.style ?? StudioBackgroundInspector.defaultStyle()
                style.fill = .color(
                    red: Double(resolved.redComponent),
                    green: Double(resolved.greenComponent),
                    blue: Double(resolved.blueComponent),
                    alpha: 1)
                model.set(\.background.style, to: style, label: StudioStrings.backgroundColor, coalesceKey: "bg-color")
            })
    }

    private func syncSolidColor(_ style: OCBackground.BackgroundStyle) {
        if case .color(let red, let green, let blue, let alpha) = style.fill {
            solidColor = Color(red: red, green: green, blue: blue, opacity: alpha)
        }
    }

    private func chooseCustomImage() {
        guard let url = model.customBackgroundPicker?() else {
            return
        }
        model.setCustomBackgroundImage(from: url)
    }

    private func styleBinding(
        _ keyPath: WritableKeyPath<OCBackground.BackgroundStyle, Double>,
        fallback: Double, label: String, key: String
    ) -> Binding<Double> {
        Binding(
            get: { model.document.background.style?[keyPath: keyPath] ?? fallback },
            set: { value in
                var style = model.document.background.style ?? StudioBackgroundInspector.defaultStyle()
                style[keyPath: keyPath] = value
                model.set(\.background.style, to: style, label: label, coalesceKey: key)
            })
    }
}

enum StudioBackgroundInspector {
    /// Default Studio background: a library gradient framing.
    /// (Qualified: SwiftUI declares its own `BackgroundStyle`.)
    static func defaultStyle() -> OCBackground.BackgroundStyle {
        OCBackground.BackgroundStyle(
            fill: .library(designID: "linear-dusk"),
            padding: 48,
            alignment: .center,
            aspect: .content,
            contentCornerRadius: 12,
            shadowRadius: 40,
            shadowOpacity: 0.35,
            shadowOffsetY: 12)
    }
}
