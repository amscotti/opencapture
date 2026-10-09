import OCDesign
import OCSettings
import SwiftUI

/// One background design choice for the picker. The settings UI never
/// imports the background engine; the app injects this listing.
public struct BackgroundDesignChoice: Sendable, Hashable, Equatable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Background preferences pane: the default design for new backgrounds.
/// Design presets are managed in the editor's Background panel.
public struct BackgroundPaneView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                if model.backgroundDesigns.isEmpty {
                    TextField(OCUIStrings.backgroundDefaultDesign, text: designBinding)
                    Text(OCUIStrings.backgroundDesignHelp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker(OCUIStrings.backgroundDefaultDesign, selection: designBinding) {
                        ForEach(model.backgroundDesigns, id: \.id) { design in
                            Text(BackgroundDesignTitles.title(for: design)).tag(design.id)
                        }
                    }
                }
            }
            Section(OCUIStrings.backgroundPresetsSection) {
                Text(
                    String(
                        format: OCUIStrings.backgroundPresetsNote,
                        String(model.snapshot.backgroundPresets.count),
                        String(model.snapshot.annotationPresets.count))
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.background)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.backgroundTitle)
        .frame(minWidth: 320)
    }

    private var designBinding: Binding<String> {
        Binding(
            get: { model.snapshot.defaultBackgroundDesignID },
            set: { value in Task { await model.update { $0.defaultBackgroundDesignID = value } } })
    }
}

/// Localized background design names. Unknown future designs fall back
/// to the injected engine name so the picker never renders blank.
public enum BackgroundDesignTitles {
    public static func title(id: String, fallback: String) -> String {
        let key = "prefs.background.design.\(id)"
        let value = OCUIStrings.text(key)
        return value == key ? fallback : value
    }

    public static func title(for design: BackgroundDesignChoice) -> String {
        title(id: design.id, fallback: design.name)
    }
}
