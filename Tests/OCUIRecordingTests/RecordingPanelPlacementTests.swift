import CoreGraphics
import OCCore
import OCUIRecording
import Testing

@Suite struct RecordingPanelPlacementTests {
    @Test func controlsStayOnAnOffsetRecordedDisplay() {
        let screen = CGRect(x: -1600, y: 300, width: 1600, height: 900)
        for corner in RecordingHUDPosition.allCases {
            let frame = RecordingPanelPlacement.frame(
                size: CGSize(width: 560, height: 48), position: corner, bounds: screen)
            #expect(screen.contains(frame), "REC-11: use the recorded display's coordinates")
        }
    }

    @Test func oversizedAndDraggedControlsAreClamped() {
        let screen = CGRect(x: 300, y: -800, width: 800, height: 600)
        let dragged = RecordingPanelPlacement.clamped(CGRect(x: -500, y: 1000, width: 160, height: 160), to: screen)
        #expect(screen.contains(dragged))
        let large = RecordingPanelPlacement.frame(
            size: CGSize(width: 1600, height: 48), position: .bottomRight, bounds: screen)
        #expect(large.minX == screen.minX)
        #expect(large.minY >= screen.minY)
    }
}
