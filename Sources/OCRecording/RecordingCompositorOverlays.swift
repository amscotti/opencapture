import CoreGraphics
import CoreText
import Foundation
import OCCore

extension RecordingCompositor {
    /// Renders only the non-screen overlay pass (camera, clicks, cursor,
    /// keys) onto a transparent canvas for GPU video export pipelines.
    public static func compositeOverlays(
        moment: FrameMoment,
        cameraFrame: CGImage?,
        decisions: FlattenedDecisions,
        outputSize: CGSize
    ) -> CGImage? {
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)
        guard
            outputWidth > 0, outputHeight > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: outputWidth, height: outputHeight,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let frame = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        context.translateBy(x: 0, y: CGFloat(outputHeight))
        context.scaleBy(x: 1, y: -1)
        drawOverlays(
            moment: moment, cameraFrame: cameraFrame, decisions: decisions, in: context, frame: frame)
        return context.makeImage()
    }

    static func drawOverlays(
        moment: FrameMoment,
        cameraFrame: CGImage?,
        decisions: FlattenedDecisions,
        in context: CGContext,
        frame: CGRect
    ) {
        if let camera = decisions.camera, camera.visible, let cameraFrame {
            drawCamera(cameraFrame, decision: camera, in: context, frame: frame)
        }
        if let style = decisions.clicks {
            for click in moment.journal.clicks(before: moment.time, window: clickWindow) {
                drawClick(click, style: style, at: moment.time, in: context)
            }
        }
        if decisions.cursor == .show, let cursor = moment.journal.cursor(at: moment.time),
            cursor.cursorVisible != false
        {
            drawCursor(cursor, scale: decisions.cursorScale, in: context)
        }
        if decisions.keysVisible {
            let events = moment.journal.keyEvents(before: moment.time, window: keyWindow)
            let kept = decisions.keysShortcutsOnly ? events.filter { $0.keyIsShortcut == true } : events
            let labels = kept.compactMap { $0.keyLabel }
            if !labels.isEmpty {
                drawKeyCaption(labels, theme: decisions.keyTheme, in: context, frame: frame)
            }
        }
    }

    private static func drawCamera(
        _ image: CGImage, decision: CameraEditDecision, in context: CGContext, frame: CGRect
    ) {
        let dest: CGRect
        if decision.fullscreen {
            dest = frame
        } else {
            dest = decision.rect.denormalize(
                frameWidth: Double(frame.width), frameHeight: Double(frame.height))
        }
        guard !dest.isNull, dest.width >= 1, dest.height >= 1 else {
            return
        }
        guard let cropped = aspectFillCrop(image: image, dest: dest) else {
            return
        }
        context.saveGState()
        clipCamera(shape: decision.shape, dest: dest, in: context)
        if decision.mirrored {
            context.translateBy(x: dest.maxX, y: dest.maxY)
            context.scaleBy(x: -1, y: -1)
        } else {
            context.translateBy(x: dest.minX, y: dest.maxY)
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(cropped, in: CGRect(origin: .zero, size: dest.size))
        context.restoreGState()
        strokeCameraBorder(shape: decision.shape, dest: dest, in: context)
    }

    /// Aspect-fill source crop of the camera frame for `dest`.
    private static func aspectFillCrop(image: CGImage, dest: CGRect) -> CGImage? {
        let sourceAspect = Double(image.width) / Double(max(image.height, 1))
        let destAspect = Double(dest.width) / Double(max(dest.height, 1))
        var crop = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if sourceAspect > destAspect {
            let width = CGFloat(Double(image.height) * destAspect)
            crop = CGRect(
                x: (CGFloat(image.width) - width) / 2, y: 0,
                width: width, height: CGFloat(image.height))
        } else {
            let height = CGFloat(Double(image.width) / max(destAspect, 0.001))
            crop = CGRect(
                x: 0, y: (CGFloat(image.height) - height) / 2,
                width: CGFloat(image.width), height: height)
        }
        return image.cropping(to: crop.integral)
    }

    private static func clipCamera(
        shape: CameraBubbleShape, dest: CGRect, in context: CGContext
    ) {
        switch shape {
        case .circle:
            context.addEllipse(in: dest)
            context.clip()
        case .square:
            context.clip(to: centeredSquare(in: dest))
        case .rectangle:
            context.clip(to: dest)
        }
    }

    /// Hairline border (white 90%) so the bubble reads on any content.
    private static func strokeCameraBorder(
        shape: CameraBubbleShape, dest: CGRect, in context: CGContext
    ) {
        context.saveGState()
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        context.setLineWidth(2)
        switch shape {
        case .circle:
            context.strokeEllipse(in: dest)
        case .square:
            context.stroke(centeredSquare(in: dest))
        case .rectangle:
            context.stroke(dest)
        }
        context.restoreGState()
    }

    private static func centeredSquare(in dest: CGRect) -> CGRect {
        let side = min(dest.width, dest.height)
        return CGRect(
            x: dest.midX - side / 2, y: dest.midY - side / 2, width: side, height: side)
    }
}
