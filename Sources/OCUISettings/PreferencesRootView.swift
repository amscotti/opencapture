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
                HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .accessibilityHidden(true)
                    TextField(OCUIStrings.searchPlaceholder, text: $searchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(OCUIStrings.searchPlaceholder)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                .padding(.vertical, 5)
                .background(
                    .quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                )
                .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                .padding(.top, OCDesignTokens.Geometry.paddingXS)
                if filteredItems.isEmpty {
                    VStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text(OCUIStrings.searchEmpty)
                            .font(OCDesignTokens.Font.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    List(filteredItems, id: \.pane, selection: $selection) { item in
                        Label(item.title, systemImage: item.symbol)
                            .lineLimit(1)
                            .tag(item.pane)
                    }
                    .listStyle(.sidebar)
                }
            }
            .navigationSplitViewColumnWidth(min: 196, ideal: 216, max: 260)
            .navigationTitle(OCUIStrings.preferencesTitle)
        } detail: {
            detailView(for: selection ?? .general)
                .contentMargins(.top, OCDesignTokens.Geometry.paddingS, for: .scrollContent)
        }
        .frame(minWidth: 640, minHeight: 420)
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
                searchText = ""
                selection = requested
                model.consumeRequestedPane()
            }
        }
        .onChange(of: searchText) { _, _ in
            if let first = filteredItems.first, !filteredItems.contains(where: { $0.pane == selection }) {
                selection = first.pane
            }
        }
    }

    @ViewBuilder
    private func detailView(for pane: SettingsPane) -> some View {
        switch pane {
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

    private struct SidebarItem {
        let pane: SettingsPane
        let title: String
        let symbol: String
        let keywords: [String]

        func matches(_ query: String) -> Bool {
            if query.isEmpty { return true }
            if title.localizedCaseInsensitiveContains(query) { return true }
            return keywords.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var sidebarItems: [SidebarItem] {
        [
            SidebarItem(
                pane: .general, title: OCUIStrings.generalTab, symbol: "gearshape",
                keywords: [
                    "login", "launch", "startup", "menu bar", "sound", "audio", "permission",
                    "screen recording", "microphone", "camera", "input monitoring", "accessibility",
                    "folder", "data", "history", "pins", "projects", "temp", "reset",
                ]),
            SidebarItem(
                pane: .screenshots, title: OCUIStrings.screenshotsTab, symbol: "camera.viewfinder",
                keywords: [
                    "format", "png", "jpeg", "heic", "quality", "cursor", "retina", "color", "srgb",
                    "notch", "freeze", "dim", "save", "folder", "desktop", "subfolder", "naming",
                    "template", "counter", "auto", "copy", "pin", "scroll", "ocr", "text", "timer",
                    "preset", "window", "shadow", "padding",
                ]),
            SidebarItem(
                pane: .recording, title: OCUIStrings.recordingTab, symbol: "video",
                keywords: [
                    "video", "mp4", "gif", "codec", "h264", "hevc", "1080p", "4k", "fps", "countdown",
                    "microphone", "mic", "system audio", "camera", "bubble", "mirror", "cursor", "click",
                    "keystroke", "keys", "hud", "sleep", "dim", "focus", "desktop", "retain",
                ]),
            SidebarItem(
                pane: .annotate, title: OCUIStrings.annotateTab, symbol: "pencil.tip.crop.circle",
                keywords: [
                    "editor", "tool", "arrow", "line", "rectangle", "ellipse", "pencil", "highlighter",
                    "text", "counter", "spotlight", "pixelate", "blur", "redact", "crop", "palette",
                    "color", "brush", "export", "close",
                ]),
            SidebarItem(
                pane: .background, title: OCUIStrings.backgroundTab, symbol: "photo",
                keywords: ["design", "wallpaper", "gradient", "mesh", "wave", "preset", "framing"]),
            SidebarItem(
                pane: .quickAccess, title: OCUIStrings.quickAccessTab, symbol: "rectangle.stack",
                keywords: ["overlay", "card", "corner", "auto close", "display", "size", "pin", "border", "shadow"]),
            SidebarItem(
                pane: .shortcuts, title: OCUIStrings.shortcutsTab, symbol: "keyboard",
                keywords: ["hotkey", "key", "binding", "rebind", "capture", "record", "global"]),
            SidebarItem(
                pane: .history, title: OCUIStrings.historyTab, symbol: "clock.arrow.circlepath",
                keywords: ["retention", "expire", "storage", "size", "clear", "delete", "restore"]),
            SidebarItem(
                pane: .advanced, title: OCUIStrings.advancedTab, symbol: "gearshape.2",
                keywords: ["url", "scheme", "opencapture://", "automation", "clear", "logs", "reset"]),
            SidebarItem(
                pane: .about, title: OCUIStrings.aboutTab, symbol: "info.circle",
                keywords: ["version", "build", "license", "gpl", "privacy", "network", "credits"]),
        ]
    }

    private var filteredItems: [SidebarItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return sidebarItems.filter { $0.matches(query) }
    }

    private var toastBinding: Binding<ToastItem?> {
        Binding(
            get: { model.toastCenter.current },
            set: { if $0 == nil { model.toastCenter.dismiss() } })
    }
}
