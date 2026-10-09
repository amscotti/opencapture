import OCDesign
import OCStudio
import SwiftUI

// MARK: - Zoom

struct ZoomInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            StudioAvailability(
                availability: model.capabilities.smartZoomControls,
                content: AnyView(smartControls))
            Divider()
            Text(StudioStrings.zoomKeys)
                .font(OCDesignTokens.Font.headline)
            Text("\(model.document.zoom.keys.count)")
                .font(OCDesignTokens.Font.readout)
                .foregroundStyle(.secondary)
            Button(StudioStrings.zoomAddKey) {
                model.addZoomKey(scale: 2)
            }
            .buttonStyle(.bordered)
            Button(StudioStrings.zoomClear) {
                model.clearZoom()
            }
            .buttonStyle(.borderless)
            .disabled(model.document.zoom.keys.isEmpty)
            Divider()
            StudioSliderRow(
                title: StudioStrings.blurIntensity,
                value: model.decisionBinding(
                    \.blur.intensity, label: StudioStrings.blurIntensity, coalesceKey: "blur-intensity"),
                range: 0...1)
        }
    }

    private var smartControls: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Text(StudioStrings.zoomSmart)
                .font(OCDesignTokens.Font.headline)
            Button(StudioStrings.zoomGenerate) {
                model.generateSmartZoom()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }
}

// MARK: - Audio

struct AudioInspector: View {
    @Bindable var model: StudioDocumentModel

    var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            sourceRow(
                title: StudioStrings.audioMic, availability: model.capabilities.micControls,
                muted: model.decisionBinding(\.audio.micMuted, label: StudioStrings.audioMic),
                gain: model.decisionBinding(
                    \.audio.micGain, label: StudioStrings.audioMic, coalesceKey: "gain-mic"))
            sourceRow(
                title: StudioStrings.audioSystem, availability: model.capabilities.systemControls,
                muted: model.decisionBinding(\.audio.systemMuted, label: StudioStrings.audioSystem),
                gain: model.decisionBinding(
                    \.audio.systemGain, label: StudioStrings.audioSystem, coalesceKey: "gain-system"))
            mixedRow
            StudioToggleRow(
                title: StudioStrings.audioMono,
                isOn: model.decisionBinding(\.audio.mono, label: StudioStrings.audioMono))
        }
    }

    private func sourceRow(
        title: String, availability: ControlAvailability, muted: Binding<Bool>, gain: Binding<Double>
    ) -> some View {
        StudioAvailability(
            availability: availability,
            content: AnyView(
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                    Text(title).font(OCDesignTokens.Font.headline)
                    StudioToggleRow(title: StudioStrings.audioMute, isOn: muted)
                    StudioSliderRow(title: StudioStrings.audioVolume, value: gain, range: 0...2)
                }))
    }

    private var mixedRow: some View {
        StudioAvailability(
            availability: model.capabilities.mixedAudioControls,
            content: AnyView(
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                    Text(StudioStrings.audioMixed).font(OCDesignTokens.Font.headline)
                    StudioToggleRow(
                        title: StudioStrings.audioMute,
                        isOn: model.decisionBinding(\.audio.mixedMuted, label: StudioStrings.audioMixed))
                    StudioSliderRow(
                        title: StudioStrings.audioVolume,
                        value: model.decisionBinding(
                            \.audio.mixedGain, label: StudioStrings.audioMixed, coalesceKey: "gain-mixed"),
                        range: 0...2)
                }))
    }
}
