import Foundation
import Testing

@testable import OCCore
@testable import OCRecording
@testable import OCSettings
@testable import OCUIRecording

@Suite struct RecordingSetupRegressionTests {
    @Test func gifFlavorIgnoresCodecUnsupportedBlockingWarning() {
        var gif = RecordingSetupSelection()
        gif.gifFlavor = true
        let permissions = RecordingPermissions(
            screen: .granted, microphone: .granted, camera: .granted, inputMonitoring: .granted)
        let warnings = RecordingSetupWarnings.evaluate(
            RecordingSetupSnapshot(
                selection: gif,
                permissions: permissions,
                microphones: [],
                cameras: [],
                capability: RecordingSetupCapability(
                    presetSupported: true, fallbackPreset: nil,
                    codecSupported: false, fallbackCodec: .h264),
                freeBytes: nil))
        #expect(!warnings.contains(where: { $0.severity == .blocking }))
    }

    @Test func circleAndSquareShapesUseUnitAspectAndClampPortraitY() {
        #expect(CameraBubbleLayout.aspectRatio(for: .circle) == 1.0)
        #expect(CameraBubbleLayout.aspectRatio(for: .square) == 1.0)
        #expect(abs(CameraBubbleLayout.aspectRatio(for: .rectangle) - (16.0 / 9.0)) < 0.001)
        let portrait = CameraBubbleLayout.rect(
            outputWidth: 600, outputHeight: 1200,
            cameraAspect: CameraBubbleLayout.aspectRatio(for: .circle),
            position: .bottomRight, widthFraction: 0.9)
        #expect(portrait.y >= CameraBubbleLayout.marginFraction)
        let landscape = CameraBubbleLayout.rect(
            outputWidth: 1920, outputHeight: 1080,
            cameraAspect: CameraBubbleLayout.aspectRatio(for: .circle),
            position: .bottomRight)
        let pixels = CameraBubbleLayout.pixels(landscape, outputWidth: 1920, outputHeight: 1080)
        #expect(abs(pixels.width - pixels.height) < 0.5)
    }
}
