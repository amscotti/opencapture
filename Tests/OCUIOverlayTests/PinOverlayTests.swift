import CoreGraphics
import Foundation
import OCUIOverlay
import Testing

@Suite struct PinGeometryTests {
    @Test func nudgeMovesOnePointPerAxis() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 150)
        #expect(
            PinGeometry.nudged(frame, direction: .arrowLeft, large: false).origin == CGPoint(x: 99, y: 100))
        #expect(
            PinGeometry.nudged(frame, direction: .arrowRight, large: false).origin == CGPoint(x: 101, y: 100))
        #expect(
            PinGeometry.nudged(frame, direction: .arrowUp, large: false).origin == CGPoint(x: 100, y: 101))
        #expect(
            PinGeometry.nudged(frame, direction: .arrowDown, large: false).origin == CGPoint(x: 100, y: 99))
        #expect(
            PinGeometry.nudged(frame, direction: .arrowRight, large: true).origin == CGPoint(x: 110, y: 100))
    }

    @Test func opacityStepsClampToFloorAndCeiling() {
        #expect(PinGeometry.steppedOpacity(0.5, delta: 1, minimum: 0.2) == 0.55)
        #expect(PinGeometry.steppedOpacity(0.5, delta: -1, minimum: 0.2) == 0.45)
        #expect(PinGeometry.steppedOpacity(1, delta: 1, minimum: 0.2) == 1)
        #expect(PinGeometry.steppedOpacity(0.2, delta: -5, minimum: 0.2) == 0.2)
    }

    @Test func overlappingFrameRestoresUntouched() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CGRect(x: 100, y: 100, width: 300, height: 200)
        #expect(PinGeometry.clampRestoredFrame(frame, visibleFrames: [visible]) == frame)
    }

    @Test func detachedFrameParksOnFirstVisibleDisplay() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let gone = CGRect(x: 5000, y: 5000, width: 300, height: 200)
        let parked = PinGeometry.clampRestoredFrame(gone, visibleFrames: [main])
        #expect(parked == CGRect(x: 0, y: 700, width: 300, height: 200))
        #expect(main.contains(parked))
    }

    @Test func tinyFrameFloorsAtMinimumSize() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let tiny = CGRect(x: 100, y: 100, width: 4, height: 4)
        let clamped = PinGeometry.clampRestoredFrame(tiny, visibleFrames: [visible])
        #expect(clamped.size == CGSize(width: PinGeometry.minPinSize, height: PinGeometry.minPinSize))
    }
}

@Suite struct QAOHideAllTests {
    @Test @MainActor func hideFlagSurvivesStackReads() {
        let model = QAOModel()
        #expect(model.overlaysHidden == false)
        model.overlaysHidden = true
        #expect(model.visibleItems.isEmpty)
        model.overlaysHidden = false
        #expect(model.overlaysHidden == false)
    }
}
