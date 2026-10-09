import Foundation
import Testing

@testable import OCUIRecording

@Suite struct CameraBubbleModelTests {
    @Test @MainActor func sizeClampsToPanelRange() {
        let model = CameraBubbleModel()
        #expect(model.size == 160)
        model.setSize(10_000)
        #expect(model.size == CameraBubbleModel.maxSize)
        model.setSize(1)
        #expect(model.size == CameraBubbleModel.minSize)
    }

    @Test @MainActor func fullscreenActionFiresCallback() {
        let model = CameraBubbleModel()
        var fired = false
        model.onToggleFullscreen = { fired = true }
        model.toggleFullscreen()
        #expect(fired)
    }
}
