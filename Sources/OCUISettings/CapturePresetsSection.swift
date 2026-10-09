import OCDesign
import OCSettings
import SwiftUI

/// Capture-preset management inside the Screenshots pane. Saving a
/// preset snapshots the current image format and window framing
/// only; the active preset applies to the next capture started
/// from the menu or a hotkey.
public struct CapturePresetsSection: View {
    @Bindable private var model: SettingsViewModel
    @State private var presetName = ""

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Section(OCUIStrings.presetSection) {
            Text(OCUIStrings.presetExplainer)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField(OCUIStrings.presetName, text: $presetName)
                Button(OCUIStrings.presetSave) {
                    savePreset()
                }
                .disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if model.snapshot.capturePresets.isEmpty {
                Text(OCUIStrings.presetEmpty)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker(OCUIStrings.presetActive, selection: activeBinding) {
                    Text(OCUIStrings.presetNone).tag(Optional<String>.none)
                    ForEach(model.snapshot.capturePresets.map(\.name), id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                ForEach(model.snapshot.capturePresets.map(\.name), id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button(OCUIStrings.presetDelete) {
                            deletePreset(named: name)
                        }
                        .buttonStyle(.link)
                    }
                }
            }
        }
    }

    private var activeBinding: Binding<String?> {
        Binding(
            get: { model.snapshot.activeCapturePresetName },
            set: { value in
                Task {
                    await model.update { $0.activeCapturePresetName = value }
                }
            })
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespaces)
        let format = model.snapshot.imageFormat.rawValue
        let framing = model.snapshot.windowFraming
        presetName = ""
        Task {
            let payload = CapturePresetPayload(format: format, framing: framing)
            guard let envelope = try? CapturePresetPayload.envelope(name: name, payload: payload) else {
                return
            }
            await model.update {
                $0.capturePresets.removeAll { $0.name == name }
                $0.capturePresets.append(envelope)
                $0.activeCapturePresetName = name
            }
        }
    }

    private func deletePreset(named name: String) {
        Task {
            await model.update {
                $0.capturePresets.removeAll { $0.name == name }
                if $0.activeCapturePresetName == name {
                    $0.activeCapturePresetName = nil
                }
            }
        }
    }
}
