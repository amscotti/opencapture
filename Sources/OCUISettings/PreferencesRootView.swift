import OCCore
import OCDesign
import OCPlatform
import OCSettings
import SwiftUI

/// Preferences window content: sidebar scaffold with General,
/// Screenshots, Recording, Annotate, Background, Quick Access,
/// Shortcuts, History, Advanced, and About panes. Hosted by the
/// SwiftUI Settings scene — the single presentation path.
public struct PreferencesRootView: View {
    @Bindable private var model: SettingsViewModel
    @State private var selection: SettingsPane? = .general
    @State private var searchText = ""

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            VStack(spacing: OCDesignTokens.Geometry.paddingS) {
                // Reserved search field: visibly disabled until search ships.
                TextField(OCUIStrings.searchPlaceholder, text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .disabled(true)
                    .help(OCUIStrings.searchReservedHelp)
                    .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                List(selection: $selection) {
                    Label(OCUIStrings.generalTab, systemImage: "gearshape")
                        .tag(SettingsPane.general)
                    Label(OCUIStrings.screenshotsTab, systemImage: "camera.viewfinder")
                        .tag(SettingsPane.screenshots)
                    Label(OCUIStrings.recordingTab, systemImage: "video")
                        .tag(SettingsPane.recording)
                    Label(OCUIStrings.annotateTab, systemImage: "pencil.tip.crop.circle")
                        .tag(SettingsPane.annotate)
                    Label(OCUIStrings.backgroundTab, systemImage: "photo")
                        .tag(SettingsPane.background)
                    Label(OCUIStrings.quickAccessTab, systemImage: "rectangle.stack")
                        .tag(SettingsPane.quickAccess)
                    Label(OCUIStrings.shortcutsTab, systemImage: "keyboard")
                        .tag(SettingsPane.shortcuts)
                    Label(OCUIStrings.historyTab, systemImage: "clock.arrow.circlepath")
                        .tag(SettingsPane.history)
                    Label(OCUIStrings.advancedTab, systemImage: "gearshape.2")
                        .tag(SettingsPane.advanced)
                    Label(OCUIStrings.aboutTab, systemImage: "info.circle")
                        .tag(SettingsPane.about)
                }
                .listStyle(.sidebar)
            }
            .navigationTitle(OCUIStrings.preferencesTitle)
        } detail: {
            switch selection ?? .general {
            case .general:
                GeneralPaneView(model: model)
            case .screenshots:
                ScreenshotsPaneView(model: model)
            case .recording:
                RecordingPaneView(model: model)
            case .annotate:
                AnnotatePaneView(model: model)
            case .background:
                BackgroundPaneView(model: model)
            case .quickAccess:
                QuickAccessPaneView(model: model)
            case .shortcuts:
                ShortcutsPaneView(model: model)
            case .history:
                HistoryPaneView(model: model)
            case .advanced:
                AdvancedPaneView(model: model)
            case .about:
                AboutPaneView()
            }
        }
        .frame(minWidth: 560, minHeight: 380)
        .ocToast(item: toastBinding)
        .ocErrorAlert(item: $model.presentedError) { error, recovery in
            if recovery == .openSettings {
                model.openSystemSettings(SettingsViewModel.systemSettingsPane(forErrorID: error.id))
            }
        }
        .task {
            await model.refreshAll()
        }
        .onChange(of: model.requestedPane, initial: true) { _, requested in
            if let requested {
                selection = requested
                model.consumeRequestedPane()
            }
        }
    }

    private var toastBinding: Binding<ToastItem?> {
        Binding(
            get: { model.toastCenter.current },
            set: { if $0 == nil { model.toastCenter.dismiss() } })
    }
}
