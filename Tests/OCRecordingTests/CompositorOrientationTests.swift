import CoreGraphics
import Foundation
import Testing

@testable import OCCore
@testable import OCRecording

@Suite struct CompositorOrientationTests {
    private func quadrantImage(width: Int, height: Int) -> CGImage? {
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let halfW = CGFloat(width) / 2
        let halfH = CGFloat(height) / 2
        // Standard CG bottom-left CTM: y >= halfH is top, y < halfH is bottom.
        // Top-left = Red, Top-right = Green, Bottom-left = Blue, Bottom-right = Yellow.
        let fills: [(rect: CGRect, components: [CGFloat])] = [
            (CGRect(x: 0, y: halfH, width: halfW, height: halfH), [1, 0, 0, 1]),
            (CGRect(x: halfW, y: halfH, width: halfW, height: halfH), [0, 1, 0, 1]),
            (CGRect(x: 0, y: 0, width: halfW, height: halfH), [0, 0, 1, 1]),
            (CGRect(x: halfW, y: 0, width: halfW, height: halfH), [1, 1, 0, 1]),
        ]
        for fill in fills {
            guard let color = CGColor(colorSpace: space, components: fill.components) else {
                return nil
            }
            context.setFillColor(color)
            context.fill(fill.rect)
        }
        return context.makeImage()
    }

    @Test func screenOrientationMatchesTopLeftOrigin() {
        guard let screen = quadrantImage(width: 320, height: 240) else {
            Issue.record("quadrant screen failed")
            return
        }
        let composed = RecordingCompositor.composite(
            screen: screen, moment: FrameMoment(journal: EventJournal(), time: 0),
            cameraFrame: nil,
            decisions: FlattenedDecisions(cursor: .hide, clicks: nil, keysVisible: false, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let composed else {
            Issue.record("composite failed")
            return
        }
        let topLeft = PixelSampler.sample(composed, x: 40, y: 30)
        let topRight = PixelSampler.sample(composed, x: 280, y: 30)
        let bottomLeft = PixelSampler.sample(composed, x: 40, y: 210)
        let bottomRight = PixelSampler.sample(composed, x: 280, y: 210)
        #expect((topLeft?.red ?? 0) > 0.9 && (topLeft?.green ?? 1) < 0.1 && (topLeft?.blue ?? 1) < 0.1)
        #expect((topRight?.green ?? 0) > 0.9 && (topRight?.red ?? 1) < 0.1 && (topRight?.blue ?? 1) < 0.1)
        #expect((bottomLeft?.blue ?? 0) > 0.9 && (bottomLeft?.red ?? 1) < 0.1 && (bottomLeft?.green ?? 1) < 0.1)
        #expect((bottomRight?.red ?? 0) > 0.9 && (bottomRight?.green ?? 0) > 0.9 && (bottomRight?.blue ?? 1) < 0.1)
    }

    @Test func cameraOrientationMatchesTopLeftOriginNormalAndMirrored() {
        guard
            let screenPixels = PixelBufferConvert.solid(width: 320, height: 240, red: 64, green: 64, blue: 64),
            let screen = PixelBufferConvert.toCGImage(screenPixels),
            let camera = quadrantImage(width: 160, height: 160)
        else {
            Issue.record("camera quadrant fixtures failed")
            return
        }
        let rect = NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let normal = RecordingCompositor.composite(
            screen: screen, moment: FrameMoment(journal: EventJournal(), time: 0),
            cameraFrame: camera,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: false,
                camera: CameraEditDecision(shape: .square, rect: rect, mirrored: false)),
            outputSize: CGSize(width: 320, height: 240))
        guard let normal else {
            Issue.record("normal camera composite failed")
            return
        }
        let normalTL = PixelSampler.sample(normal, x: 130, y: 90)
        let normalTR = PixelSampler.sample(normal, x: 190, y: 90)
        let normalBL = PixelSampler.sample(normal, x: 130, y: 150)
        let normalBR = PixelSampler.sample(normal, x: 190, y: 150)
        #expect((normalTL?.red ?? 0) > 0.9 && (normalTL?.green ?? 1) < 0.1 && (normalTL?.blue ?? 1) < 0.1)
        #expect((normalTR?.green ?? 0) > 0.9 && (normalTR?.red ?? 1) < 0.1 && (normalTR?.blue ?? 1) < 0.1)
        #expect((normalBL?.blue ?? 0) > 0.9 && (normalBL?.red ?? 1) < 0.1 && (normalBL?.green ?? 1) < 0.1)
        #expect((normalBR?.red ?? 0) > 0.9 && (normalBR?.green ?? 0) > 0.9 && (normalBR?.blue ?? 1) < 0.1)

        let mirrored = RecordingCompositor.composite(
            screen: screen, moment: FrameMoment(journal: EventJournal(), time: 0),
            cameraFrame: camera,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: false,
                camera: CameraEditDecision(shape: .square, rect: rect, mirrored: true)),
            outputSize: CGSize(width: 320, height: 240))
        guard let mirrored else {
            Issue.record("mirrored camera composite failed")
            return
        }
        // Horizontal mirror swaps left<->right while keeping top upright.
        let mirroredTL = PixelSampler.sample(mirrored, x: 130, y: 90)
        let mirroredTR = PixelSampler.sample(mirrored, x: 190, y: 90)
        let mirroredBL = PixelSampler.sample(mirrored, x: 130, y: 150)
        let mirroredBR = PixelSampler.sample(mirrored, x: 190, y: 150)
        #expect((mirroredTL?.green ?? 0) > 0.9 && (mirroredTL?.red ?? 1) < 0.1 && (mirroredTL?.blue ?? 1) < 0.1)
        #expect((mirroredTR?.red ?? 0) > 0.9 && (mirroredTR?.green ?? 1) < 0.1 && (mirroredTR?.blue ?? 1) < 0.1)
        #expect((mirroredBL?.red ?? 0) > 0.9 && (mirroredBL?.green ?? 0) > 0.9 && (mirroredBL?.blue ?? 1) < 0.1)
        #expect((mirroredBR?.blue ?? 0) > 0.9 && (mirroredBR?.red ?? 1) < 0.1 && (mirroredBR?.green ?? 1) < 0.1)
    }

    @Test func keyCaptionHonorsLightTheme() {
        let suite = CompositorTests()
        guard let fixtures = suite.fixtures() else {
            Issue.record("fixtures failed")
            return
        }
        let journal = suite.journalWithOverlays()
        let light = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journal, time: 1.96),
            cameraFrame: nil,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: true, keyTheme: .light, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        let dark = RecordingCompositor.composite(
            screen: fixtures.screen, moment: FrameMoment(journal: journal, time: 1.96),
            cameraFrame: nil,
            decisions: FlattenedDecisions(
                cursor: .hide, clicks: nil, keysVisible: true, keyTheme: .dark, camera: nil),
            outputSize: CGSize(width: 320, height: 240))
        guard let light, let dark else {
            Issue.record("key theme composite failed")
            return
        }
        let lightEdge = PixelSampler.sample(light, x: 160, y: 210)
        let darkEdge = PixelSampler.sample(dark, x: 160, y: 210)
        #expect((lightEdge?.brightness ?? 0) > (darkEdge?.brightness ?? 1) + 0.3)
    }
}
