import OCDesign
import OCPlatform
import OCSettings
import SwiftUI

/// General preferences pane: launch at login, menu-bar icon, sounds, and
/// managed data-folder shortcuts. Every control applies instantly.
public struct GeneralPaneView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Toggle(OCUIStrings.launchAtLogin, isOn: launchBinding)
                    .help(OCUIStrings.launchAtLoginHelp)
                Text(loginStateText)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(loginStateText)
            }
            Section {
                Toggle(OCUIStrings.hideMenuBarIcon, isOn: iconBinding)
                    .help(OCUIStrings.hideMenuBarIconHelp)
                Toggle(OCUIStrings.soundsEnabled, isOn: soundsBinding)
                    .help(OCUIStrings.soundsHelp)
            }
            PermissionsSectionView(model: model)
            Section(OCUIStrings.dataSection) {
                Text(OCUIStrings.dataHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 110), alignment: .leading)
                    ],
                    alignment: .leading,
                    spacing: OCDesignTokens.Geometry.paddingS
                ) {
                    revealButton(title: OCUIStrings.revealHistory, url: OCPaths.default().history)
                    revealButton(title: OCUIStrings.revealProjects, url: OCPaths.default().projects)
                    revealButton(title: OCUIStrings.revealPins, url: OCPaths.default().pins)
                    revealButton(title: OCUIStrings.revealTemp, url: OCPaths.default().temp)
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.general)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.generalTitle)
        .frame(minWidth: 320)
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { model.loginState == .enabled },
            set: { enabled in
                Task {
                    await model.setLaunchAtLogin(enabled)
                }
            })
    }

    private var iconBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.menuBarIconHidden },
            set: { hidden in
                Task {
                    await model.setMenuBarIconHidden(hidden)
                }
            })
    }

    private var soundsBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.soundsEnabled },
            set: { enabled in
                Task {
                    await model.setSoundsEnabled(enabled)
                }
            })
    }

    private var loginStateText: String {
        switch model.loginState {
        case .enabled: return OCUIStrings.loginStateEnabled
        case .disabled: return OCUIStrings.loginStateDisabled
        case .unknown: return OCUIStrings.loginStateUnknown
        }
    }

    private func revealButton(title: String, url: URL) -> some View {
        Button(title) {
            model.revealInFinder(url)
        }
        .buttonStyle(.link)
    }
}
