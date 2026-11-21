import OCBackground
import OCDesign
import SwiftUI

struct BackgroundInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioToggleRow(title: StudioStrings.backgroundNone, isOn: backgroundNone)
            if model.document.background.style != nil {
                StudioSliderRow(
                    title: StudioStrings.backgroundPadding,
                    value: styleBinding(
                        \.padding, fallback: 48, label: StudioStrings.backgroundPadding, key: "bg-padding"),
                    range: 0...160)
                StudioSliderRow(
                    title: StudioStrings.backgroundCornerRadius,
                    value: styleBinding(
                        \.contentCornerRadius, fallback: 12, label: StudioStrings.backgroundCornerRadius,
                        key: "bg-radius"),
                    range: 0...48)
                StudioSliderRow(
                    title: StudioStrings.backgroundShadow,
                    value: styleBinding(
                        \.shadowOpacity, fallback: 0.35, label: StudioStrings.backgroundShadow, key: "bg-shadow"),
                    range: 0...1)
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
