import CoreGraphics
import Foundation
import Testing

@testable import OCCore
@testable import OCRecording

@Suite struct CompositorTests {
    /// Solid mid-gray screen plus a green camera frame, 320×240.
    func fixtures() -> (screen: CGImage, camera: CGImage)? {
        guard
            let screenPixels = PixelBufferConvert.solid(
                width: 320, height: 240, red: 128, green: 128, blue: 128),
            let cameraPixels = PixelBufferConvert.solid(
                width: 160, height: 120, red: 0, green: 200, blue: 0),
            let screen = PixelBufferConvert.toCGImage(screenPixels),
            let camera = PixelBufferConvert.toCGImage(cameraPixels)
        else {
            return nil
        }
        return (screen, camera)
    }

    func journalWithOverlays() -> EventJournal {
        var journal = EventJournal()
        _ = journal.append(
            JournalEvent(kind: .cursor, outputTime: 1, x: 50, y: 60, cursorVisible: true))
        _ = journal.append(
            JournalEvent(kind: .click, outputTime: 1.9, x: 200, y: 150, button: 1, clickCount: 1))
        _ = journal.append(
            JournalEvent(kind: .key, outputTime: 1.95, keyLabel: "T", keyIsShortcut: false))
        return journal
    }

    @Test func cursorRendersWhiteTipAtJournalPosition() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.5),
            cameraFrame: nil, decisions: FlattenedDecisions(keysVisible: false, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        // Inside the arrow blade reads near-white (the tip pixel
        // itself sits on the black outline); far pixels stay gray.
        let tip = PixelSampler.sample(composed, x: 51, y: 65)
        #expect((tip?.brightness ?? 0) > 0.9)
        let far = PixelSampler.sample(composed, x: 10, y: 10)
        #expect(abs((far?.brightness ?? 0) - 0.5) < 0.08)
    }

    @Test func hiddenCursorLeavesSourceUntouched() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.5),
            cameraFrame: nil,
            decisions: FlattenedDecisions(cursor: .hide, clicks: nil, keysVisible: false, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        let tip = PixelSampler.sample(composed, x: 52, y: 62)
        #expect(abs((tip?.brightness ?? 0) - 0.5) < 0.08)
    }

    @Test func clickRingPaintsStyleColorNearClick() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        var style = ClickVisualizationStyle()
        style.animate = false
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.95),
            cameraFrame: nil,
            decisions: FlattenedDecisions(cursor: .hide, clicks: style, keysVisible: false, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        // Static ring radius = diameter/2 = 22: scan the ring band
        // for style-blue pixels (blue clearly above red).
        var blueCount = 0
        for deltaX in -26...26 {
            for deltaY in -26...26 {
                let distance = (Double(deltaX * deltaX + deltaY * deltaY)).squareRoot()
                guard abs(distance - 22) < 3 else {
                    continue
                }
                if let pixel = PixelSampler.sample(composed, x: 200 + deltaX, y: 150 + deltaY),
                    pixel.blue > pixel.red + 0.2
                {
                    blueCount += 1
                }
            }
        }
        #expect(blueCount > 20)
    }

    @Test func keyCaptionRendersTopHeavyT() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.97),
            cameraFrame: nil,
            decisions: FlattenedDecisions(cursor: .hide, clicks: nil, keysVisible: true, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        // Caption bar sits at the bottom center: dark bar pixels plus
        // bright text pixels must both exist.
        let bar = captionBarCounts(composed)
        #expect(bar.dark > 500)
        #expect(bar.bright > 20)
        // Orientation proof: "T" carries its ink on top. The text
        // column band around the bar center must be top-heavy.
        let ink = captionInkSplit(composed)
        #expect(ink.top > ink.bottom)
    }

    private func captionBarCounts(_ composed: CGImage) -> (dark: Int, bright: Int) {
        var dark = 0
        var bright = 0
        for pointX in 100..<220 {
            for pointY in 180..<232 {
                guard let pixel = PixelSampler.sample(composed, x: pointX, y: pointY) else {
                    continue
                }
                if pixel.brightness < 0.25 {
                    dark += 1
                } else if pixel.brightness > 0.85 {
                    bright += 1
                }
            }
        }
        return (dark, bright)
    }

    private func captionInkSplit(_ composed: CGImage) -> (top: Int, bottom: Int) {
        var topInk = 0
        var bottomInk = 0
        for pointX in 150..<170 {
            for pointY in 180..<232 {
                guard
                    let pixel = PixelSampler.sample(composed, x: pointX, y: pointY),
                    pixel.brightness > 0.85
                else {
                    continue
                }
                if pointY < 206 {
                    topInk += 1
                } else {
                    bottomInk += 1
                }
            }
        }
        return (topInk, bottomInk)
    }

    @Test func cameraBubbleClipsShapeAndMirrors() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let decision = CameraEditDecision(
            shape: .circle,
            rect: NormalizedRect(x: 0.7, y: 0.65, width: 0.25, height: 0.25),
            mirrored: false)
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.5),
            cameraFrame: fixtures.camera,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: false, camera: decision),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        // Bubble center (264, 186) reads green; the clipped corner of
        // the dest rect stays gray.
        let center = PixelSampler.sample(composed, x: 264, y: 186)
        #expect((center?.green ?? 0) > 0.6)
        #expect((center?.red ?? 1) < 0.3)
        let corner = PixelSampler.sample(composed, x: 226, y: 158)
        #expect(abs((corner?.brightness ?? 0) - 0.5) < 0.1)
    }

    @Test func fullscreenCameraCoversFrame() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let decision = CameraEditDecision(
            shape: .rectangle,
            rect: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
            mirrored: false, fullscreen: true)
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.5),
            cameraFrame: fixtures.camera,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: false, camera: decision),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        let pixel = PixelSampler.sample(composed, x: 20, y: 20)
        #expect((pixel?.green ?? 0) > 0.6)
    }

    @Test func hiddenCameraLeavesSourceUntouched() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let decision = CameraEditDecision(
            shape: .rectangle,
            rect: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
            mirrored: false, fullscreen: true, visible: false)
        let composed = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journalWithOverlays(), time: 1.5),
            cameraFrame: fixtures.camera,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: false, camera: decision),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        // Fullscreen-but-hidden: the gray source shows through.
        let pixel = PixelSampler.sample(composed, x: 20, y: 20)
        #expect(abs((pixel?.brightness ?? 0) - 0.5) < 0.1)
    }

    @Test func compositeIsDeterministic() {
        guard let fixtures = fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let journal = journalWithOverlays()
        let decisions = FlattenedDecisions(keysVisible: true, camera: CameraEditDecision())
        let first = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journal, time: 1.96),
            cameraFrame: fixtures.camera, decisions: decisions,
            outputSize: CGSize(width: 320, height: 240))
        let second = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journal, time: 1.96),
            cameraFrame: fixtures.camera, decisions: decisions,
            outputSize: CGSize(width: 320, height: 240))
        guard let first, let second else {
            Issue.record("composite failed")
            return
        }
        #expect(PixelSampler.differingPixelCount(first, second) == 0)
    }
}
