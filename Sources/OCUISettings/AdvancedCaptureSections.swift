import OCDesign
import OCSettings
import SwiftUI

/// Advanced-capture sections of the Screenshots pane: scrolling
/// defaults, All-In-One entry, self timer, environment, and text
/// capture. Split from the pane so both files stay under the
/// body-length rule; every control applies instantly like the rest.
public struct AdvancedCaptureSections: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Section(OCUIStrings.scrollSection) {
            Picker(OCUIStrings.scrollDirection, selection: scrollDirectionBinding) {
                Text(OCUIStrings.scrollVertical).tag(ScrollDirection.vertical)
                Text(OCUIStrings.scrollHorizontal).tag(ScrollDirection.horizontal)
            }
            Picker(OCUIStrings.scrollMode, selection: scrollModeBinding) {
                Text(OCUIStrings.scrollManual).tag(ScrollCaptureMode.manual)
                Text(OCUIStrings.scrollAutomatic).tag(ScrollCaptureMode.automatic)
            }
            LabeledContent(OCUIStrings.scrollSpeed) {
                HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                    Slider(value: scrollSpeedBinding, in: 0.5...4, step: 0.5)
                        .labelsHidden()
                        .accessibilityLabel(OCUIStrings.scrollSpeed)
                    Text(String(format: "%.1f×", model.snapshot.scrollSpeed))
                        .font(OCDesignTokens.Font.readout)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            }
            Toggle(OCUIStrings.scrollWarnEnable, isOn: warnEnabledBinding)
            if model.snapshot.scrollWarningLengthPixels != nil {
                // Capped at the engine's hard 16,000px stitch limit:
                // higher warnings would never fire (the engine
                // clamps), so the UI must not offer them.
                Stepper(
                    "\(OCUIStrings.scrollWarnPixels): \(warnPixels)",
                    value: warnPixelsBinding, in: 2_000...16_000, step: 1_000)
            }
        }
        Section(OCUIStrings.aioSection) {
            Picker(OCUIStrings.aioDefault, selection: aioBinding) {
                Text(OCUIStrings.aioArea).tag(AIODefaultMode.area)
                Text(OCUIStrings.aioWindow).tag(AIODefaultMode.window)
                Text(OCUIStrings.aioDisplay).tag(AIODefaultMode.display)
                Text(OCUIStrings.aioScroll).tag(AIODefaultMode.scroll)
                Text(OCUIStrings.aioText).tag(AIODefaultMode.text)
            }
            Toggle(OCUIStrings.aioRemember, isOn: aioRememberBinding)
        }
        Section(OCUIStrings.timerSection) {
            Picker(OCUIStrings.timerDelay, selection: timerBinding) {
                Text(OCUIStrings.timerOff).tag(0)
                Text(OCUIStrings.timer3).tag(3)
                Text(OCUIStrings.timer5).tag(5)
                Text(OCUIStrings.timer10).tag(10)
            }
        }
        Section(OCUIStrings.envSection) {
            Toggle(OCUIStrings.envHideIcons, isOn: hideIconsBinding)
                .help(OCUIStrings.envHideIconsHelp)
        }
        Section(OCUIStrings.textSection) {
            Toggle(OCUIStrings.textKeepBreaks, isOn: keepBreaksBinding)
            Toggle(OCUIStrings.textLinks, isOn: linkDetectionBinding)
        }
    }

    // MARK: - Bindings

    private func setting<T: Sendable>(
        _ keyPath: KeyPath<OCSettingsSnapshot, T>,
        set: @escaping @Sendable (inout OCSettingsSnapshot, T) -> Void
    ) -> Binding<T> {
        Binding(
            get: { model.snapshot[keyPath: keyPath] },
            set: { value in
                Task {
                    await model.update { set(&$0, value) }
                }
            })
    }

    private var scrollDirectionBinding: Binding<ScrollDirection> {
        setting(\.scrollDirection) { $0.scrollDirection = $1 }
    }

    private var scrollModeBinding: Binding<ScrollCaptureMode> {
        setting(\.scrollMode) { $0.scrollMode = $1 }
    }

    private var scrollSpeedBinding: Binding<Double> {
        setting(\.scrollSpeed) { $0.scrollSpeed = $1 }
    }

    private var warnEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.scrollWarningLengthPixels != nil },
            set: { enabled in
                Task {
                    await model.update { $0.scrollWarningLengthPixels = enabled ? 16_000 : nil }
                }
            })
    }

    private var warnPixels: Int {
        model.snapshot.scrollWarningLengthPixels ?? 16_000
    }

    private var warnPixelsBinding: Binding<Int> {
        Binding(
            get: { warnPixels },
            set: { value in
                Task {
                    await model.update { $0.scrollWarningLengthPixels = value }
                }
            })
    }

    private var aioBinding: Binding<AIODefaultMode> {
        setting(\.aioDefaultMode) { $0.aioDefaultMode = $1 }
    }

    private var aioRememberBinding: Binding<Bool> {
        setting(\.aioRememberSelection) { $0.aioRememberSelection = $1 }
    }

    private var timerBinding: Binding<Int> {
        setting(\.selfTimerSeconds) { $0.selfTimerSeconds = $1 }
    }

    private var hideIconsBinding: Binding<Bool> {
        setting(\.excludeDesktopIcons) { $0.excludeDesktopIcons = $1 }
    }

    private var keepBreaksBinding: Binding<Bool> {
        setting(\.ocrKeepLineBreaks) { $0.ocrKeepLineBreaks = $1 }
    }

    private var linkDetectionBinding: Binding<Bool> {
        setting(\.ocrLinkDetection) { $0.ocrLinkDetection = $1 }
    }
}
