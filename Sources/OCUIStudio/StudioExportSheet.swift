import OCCore
import OCDesign
import OCStudio
import SwiftUI

/// Export sheet: preset choice, destination, progress, and cancel.
/// Preset rows name their fixed dimensions so the choice is explicit.
public struct StudioExportSheet: View {
    @Bindable var model: StudioExportModel
    var onChooseDestination: (() -> URL?)?
    var onDismiss: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    public init(
        model: StudioExportModel, onChooseDestination: (() -> URL?)? = nil, onDismiss: (() -> Void)? = nil
    ) {
        self.model = model
        self.onChooseDestination = onChooseDestination
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(StudioStrings.exportTitle)
                .font(OCDesignTokens.Font.title)
            presetPicker
            destinationRow
            if model.isExporting {
                ProgressView(value: model.progress) {
                    Text(StudioStrings.exportRendering)
                        .font(OCDesignTokens.Font.body)
                }
                .progressViewStyle(.linear)
            }
            if let message = model.errorMessage {
                Text(message)
                    .font(OCDesignTokens.Font.body)
                    .foregroundStyle(OCDesignTokens.Color.errorRed)
            }
            if model.isFinished {
                Text(StudioStrings.exportDone)
                    .font(OCDesignTokens.Font.body)
                    .foregroundStyle(OCDesignTokens.Color.successGreen)
            }
            if let report = model.encoderReport {
                Text(encoderLine(report))
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
            buttonRow
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(minWidth: 420)
        .ocErrorAlert(item: $model.presentedError, onRecovery: handleRecovery)
    }

    private func handleRecovery(_ recovery: OCError.Recovery) {
        // Retry re-runs the export against the current destination;
        // the alert clears itself and a repeat failure re-presents.
        if recovery == .retry {
            model.start()
        }
    }

    private var presetPicker: some View {
        Picker(StudioStrings.exportPreset, selection: $model.preset) {
            ForEach(StudioExportPreset.builtins) { preset in
                Text(presetRowLabel(preset)).tag(preset)
            }
        }
        .pickerStyle(.radioGroup)
        .disabled(model.isExporting)
    }

    private func presetRowLabel(_ preset: StudioExportPreset) -> String {
        if preset.id == StudioExportPreset.sourceSize.id {
            return preset.displayName
        }
        return "\(preset.displayName) — \(preset.width)×\(preset.height)"
    }

    private var destinationRow: some View {
        HStack {
            Text(StudioStrings.exportDestination)
                .font(OCDesignTokens.Font.body)
            Spacer()
            Text(model.destination?.lastPathComponent ?? "—")
                .font(OCDesignTokens.Font.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button(StudioStrings.exportChoose) {
                model.destination = onChooseDestination?()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isExporting)
        }
    }

    private var buttonRow: some View {
        HStack {
            Spacer()
            if model.isExporting {
                Button(StudioStrings.exportContinueEditing) { closeControls() }
                    .buttonStyle(.borderless)
                Button(StudioStrings.exportCancel, role: .cancel) {
                    model.requestCancel()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
            } else if model.isFinished {
                Button(StudioStrings.cancel) {
                    closeControls()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.defaultAction)
            } else {
                Button(StudioStrings.cancel, role: .cancel) {
                    closeControls()
                }
                .buttonStyle(.borderless)
                Button(StudioStrings.exportStart) {
                    model.start()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canStart)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func encoderLine(_ report: StudioHardware.EncoderReport) -> String {
        "codec=\(report.codec.rawValue) backend=\(report.backend.rawValue)"
    }

    private func closeControls() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }
}
