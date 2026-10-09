import OCCore
import OCUIRecording
import Testing

@Suite @MainActor struct RecordingCapabilityProbeTests {
    @Test func startIsDisabledWhileTheChosenConfigurationIsBeingChecked() {
        let model = RecordingSetupModel()
        let probe = model.beginCapabilityProbe()
        #expect(!model.canStart)
        #expect(model.completeCapabilityProbe(probe, verdict: RecordingSetupCapability()))
        #expect(model.canStart)
    }

    @Test func supersededProbeCannotChangeTheCurrentVerdict() {
        let model = RecordingSetupModel()
        let old = model.beginCapabilityProbe()
        model.selection.preset = .smooth1080p60
        let current = model.beginCapabilityProbe()
        let unsupported = RecordingSetupCapability(presetSupported: false, fallbackPreset: .balanced1080p30)
        #expect(!model.completeCapabilityProbe(old, verdict: unsupported))
        #expect(!model.canStart)
        #expect(model.completeCapabilityProbe(current, verdict: RecordingSetupCapability()))
        #expect(model.selection.preset == .smooth1080p60, "REC-02: preserve the user's choice")
        #expect(model.canStart)
    }

    @Test func codecChangeInvalidatesThePriorProbeEvenBeforeAnotherRequest() {
        let model = RecordingSetupModel()
        let old = model.beginCapabilityProbe()
        model.selection.codec = .hevc
        #expect(!model.completeCapabilityProbe(old, verdict: RecordingSetupCapability()))
        #expect(!model.canStart)
    }

    @Test func unsupportedConfigurationsDoNotStartOrSilentlyFallBack() {
        let model = RecordingSetupModel()
        model.selection.preset = .smooth1080p60
        let probe = model.beginCapabilityProbe()
        model.completeCapabilityProbe(
            probe, verdict: RecordingSetupCapability(presetSupported: false, fallbackPreset: .balanced1080p30))
        #expect(!model.canStart)
        #expect(model.selection.preset == .smooth1080p60)
    }
}
