import CoreGraphics
import Foundation
import OCPlatform
import OCSettings
import OCUIOverlay
import Testing

@Suite struct ModeSwitchTests {
    @Test func digitsMapToModes() {
        #expect(OverlayMode.shortcut(keyCode: 18) == .area)
        #expect(OverlayMode.shortcut(keyCode: 19) == .window)
        #expect(OverlayMode.shortcut(keyCode: 20) == .display)
        #expect(OverlayMode.shortcut(keyCode: 21) == .scroll)
        #expect(OverlayMode.shortcut(keyCode: 23) == .text)
        #expect(OverlayMode.shortcut(keyCode: 22) == .record)
        #expect(OverlayMode.shortcut(keyCode: 36) == nil)
        #expect(OverlayMode.area.shortcutDigit == "1")
        #expect(OverlayMode.text.shortcutDigit == "5")
        #expect(OverlayMode.record.shortcutDigit == "6")
    }

    @Test @MainActor func switchModeDropsDragButKeepsFinishedSelection() {
        let main = DisplaySnapshot(
            displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2, isMain: true)
        let model = SelectionModel(displays: [main], windows: [], mainHeightPoints: 800)
        // Mid-drag switch: the half-drawn region is dropped.
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: main)
        #expect(model.phase == .dragging)
        model.switchMode(to: .scroll)
        #expect(model.mode == .scroll)
        #expect(model.phase == .idle)
        #expect(model.selectionAppKit == nil)
        // Finished selection survives across region modes.
        model.refineAfterRelease = true
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: main)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: main)
        model.pointerUp(controlHeld: false)
        #expect(model.phase == .refine)
        let kept = model.selectionAppKit
        model.switchMode(to: .text)
        #expect(model.mode == .text)
        #expect(model.selectionAppKit == kept)
    }
}

@Suite struct ScrollSetupModelTests {
    @Test @MainActor func defaultsComeFromSnapshot() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.scrollDirection = .horizontal
        snapshot.scrollMode = .automatic
        snapshot.scrollSpeed = 3
        let model = ScrollSetupModel(snapshot: snapshot)
        #expect(model.direction == .horizontal)
        #expect(model.mode == .automatic)
        #expect(model.speed == 3)
        #expect(model.canStart)
    }

    @Test @MainActor func speedClampsToStepperRange() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.scrollSpeed = 99
        #expect(ScrollSetupModel(snapshot: snapshot).speed == 4)
        snapshot.scrollSpeed = 0
        #expect(ScrollSetupModel(snapshot: snapshot).speed == 0.5)
    }
}

@Suite struct ScrollProgressModelTests {
    @Test @MainActor func stopAndFinishAreStickyRequests() {
        let model = ScrollProgressModel()
        #expect(!model.stopRequested && !model.finishRequested)
        model.frames = 7
        model.lengthPixels = 2400
        model.requestStop()
        #expect(model.stopRequested)
        #expect(!model.finishRequested)
        model.requestFinish()
        #expect(model.finishRequested)
    }

    @Test @MainActor func captureRequestIsTakeOnce() {
        let model = ScrollProgressModel()
        model.showsCaptureButton = true
        #expect(!model.takeCaptureRequest())
        model.requestCapture()
        #expect(model.takeCaptureRequest())
        // Taken requests do not repeat: one press, one frame.
        #expect(!model.takeCaptureRequest())
    }
}

@Suite struct CountdownModelTests {
    @Test @MainActor func ticksDownToFinished() {
        let model = CountdownModel()
        model.start(seconds: 2)
        #expect(model.isRunning && !model.isFinished)
        model.tick()
        #expect(model.secondsRemaining == 1 && model.isRunning)
        model.tick()
        #expect(model.secondsRemaining == 0 && model.isFinished && !model.isRunning)
        // Late ticks after finishing are no-ops, never negative.
        model.tick()
        #expect(model.secondsRemaining == 0 && model.isFinished)
    }

    @Test @MainActor func cancelDisarmsTheTimer() {
        let model = CountdownModel()
        model.start(seconds: 5)
        model.cancel()
        #expect(!model.isRunning && model.isCancelled && !model.isFinished)
        // A tick racing Cancel cannot fire the capture.
        model.tick()
        #expect(!model.isFinished)
    }

    @Test @MainActor func zeroSecondsFinishesImmediately() {
        let model = CountdownModel()
        model.start(seconds: 0)
        #expect(model.isFinished && !model.isRunning)
    }
}

@Suite struct TextResultModelTests {
    @Test @MainActor func findingsReflectContent() {
        let empty = TextResultModel(text: "")
        #expect(!empty.hasFindings)
        let text = TextResultModel(text: "hello")
        #expect(text.hasFindings)
        let link = TextResultModel(
            text: "",
            links: [TextResultLink(title: "Docs", url: URL(string: "https://example.com")!)])
        #expect(link.hasFindings)
        let code = TextResultModel(text: "", qrPayloads: ["payload"])
        #expect(code.hasFindings)
    }

    @Test @MainActor func recognizingStartsEmptyAndFillsIn() {
        let model = TextResultModel(text: "", isRecognizing: true)
        #expect(model.isRecognizing && !model.hasFindings)
        model.text = "hello"
        model.isRecognizing = false
        #expect(model.hasFindings)
    }
}
