import Foundation
import OCCore

/// The exact selection a capability result belongs to (REC-02). Results
/// from earlier selections must never overwrite a newer verdict.
public struct RecordingCapabilityProbe: Sendable, Equatable {
    public let id: UUID
    public let preset: RecordingQualityPreset
    public let codec: RecordingVideoCodec
    public let gifFlavor: Bool
}

extension RecordingSetupModel {
    public func beginCapabilityProbe() -> RecordingCapabilityProbe {
        let probe = RecordingCapabilityProbe(
            id: UUID(), preset: selection.preset, codec: selection.codec, gifFlavor: selection.gifFlavor)
        activeProbe = probe
        isCheckingCapability = true
        return probe
    }

    @discardableResult
    public func completeCapabilityProbe(_ probe: RecordingCapabilityProbe, verdict: RecordingSetupCapability) -> Bool {
        guard activeProbe == probe, selection.preset == probe.preset,
            selection.codec == probe.codec, selection.gifFlavor == probe.gifFlavor
        else {
            return false
        }
        capability = verdict
        activeProbe = nil
        isCheckingCapability = false
        return true
    }
}
