import OCDesign
import OCSettings
import SwiftUI

/// Quick Access preferences pane: overlay corner, auto-close timing,
/// and active-display placement. Every control applies instantly.
public struct QuickAccessPaneView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Picker(OCUIStrings.qaoCorner, selection: cornerBinding) {
                    Text(OCUIStrings.qaoCornerTopLeft).tag(QAOCorner.topLeft)
                    Text(OCUIStrings.qaoCornerTopRight).tag(QAOCorner.topRight)
                    Text(OCUIStrings.qaoCornerBottomLeft).tag(QAOCorner.bottomLeft)
                    Text(OCUIStrings.qaoCornerBottomRight).tag(QAOCorner.bottomRight)
                }
                Toggle(OCUIStrings.qaoActiveDisplay, isOn: activeDisplayBinding)
                Picker(OCUIStrings.qaoCardSize, selection: cardSizeBinding) {
                    Text(OCUIStrings.qaoCardSizeCompact).tag(QAOCardSize.compact)
                    Text(OCUIStrings.qaoCardSizeRegular).tag(QAOCardSize.regular)
                    Text(OCUIStrings.qaoCardSizeLarge).tag(QAOCardSize.large)
                }
            }
            Section {
                Picker(OCUIStrings.qaoAutoClose, selection: autoCloseBinding) {
                    Text(OCUIStrings.qaoAutoCloseNever).tag(nil as Double?)
                    ForEach(AutoCloseOption.options, id: \.seconds) { option in
                        Text(option.label).tag(option.seconds as Double?)
                    }
                }
            }
            Section(OCUIStrings.pinSection) {
                Toggle(OCUIStrings.pinBorder, isOn: pinBorderBinding)
                Toggle(OCUIStrings.pinShadow, isOn: pinShadowBinding)
                LabeledContent(OCUIStrings.pinCorners) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(value: pinCornerBinding, in: 0...24, step: 1)
                            .labelsHidden()
                            .accessibilityLabel(OCUIStrings.pinCorners)
                        Text(OCUIStrings.points(model.snapshot.pinAppearance.cornerRadius))
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.quickAccess)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.quickAccessTitle)
        .frame(minWidth: 320)
    }

    private var cornerBinding: Binding<QAOCorner> {
        Binding(
            get: { model.snapshot.qaoCorner },
            set: { value in Task { await model.update { $0.qaoCorner = value } } })
    }

    private var activeDisplayBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.qaoShowOnActiveDisplay },
            set: { value in Task { await model.update { $0.qaoShowOnActiveDisplay = value } } })
    }

    private var cardSizeBinding: Binding<QAOCardSize> {
        Binding(
            get: { model.snapshot.qaoCardSize },
            set: { value in Task { await model.update { $0.qaoCardSize = value } } })
    }

    private var autoCloseBinding: Binding<Double?> {
        Binding(
            get: { model.snapshot.qaoAutoCloseSeconds },
            set: { value in Task { await model.update { $0.qaoAutoCloseSeconds = value } } })
    }

    private var pinBorderBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.pinAppearance.showsBorder },
            set: { value in Task { await model.update { $0.pinAppearance.showsBorder = value } } })
    }

    private var pinShadowBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.pinAppearance.showsShadow },
            set: { value in Task { await model.update { $0.pinAppearance.showsShadow = value } } })
    }

    private var pinCornerBinding: Binding<Double> {
        Binding(
            get: { model.snapshot.pinAppearance.cornerRadius },
            set: { value in Task { await model.update { $0.pinAppearance.cornerRadius = value } } })
    }
}

/// Auto-close choices: seconds up to 10 minutes, or never.
private struct AutoCloseOption {
    let seconds: Double
    let label: String

    static var options: [AutoCloseOption] {
        let seconds = [3.0, 5.0, 8.0, 10.0, 30.0, 60.0, 300.0, 600.0]
        return seconds.map { value in
            AutoCloseOption(seconds: value, label: label(for: value))
        }
    }

    private static func label(for seconds: Double) -> String {
        if seconds < 60 {
            return String(format: OCUIStrings.qaoAutoCloseSeconds, String(Int(seconds)))
        }
        return String(format: OCUIStrings.qaoAutoCloseMinutes, String(Int(seconds / 60)))
    }
}
