import CoreGraphics
import CoreText
import Foundation
import OCCore

/// Flattened-export decisions: everything the export may change
/// without a new recording (DoD 2's minimal recomposition). Cursor
/// placement/size, click styling, key captions, camera geometry, and
/// the audio mix are all data applied here — the sources stay clean.
public struct FlattenedDecisions: Sendable, Equatable {
    public var cursor: RecordingCursorMode
    public var cursorScale: Double
    public var clicks: ClickVisualizationStyle?
    public var keysVisible: Bool
    /// True keeps shortcut events only (the journal's shortcut flag).
    /// The flattened export default stays false (all keys).
    public var keysShortcutsOnly: Bool
    public var keyTheme: KeyDisplayTheme
    public var camera: CameraEditDecision?
    public var micGain: Double
    public var systemGain: Double
    public var monoMix: Bool

    public init(
        cursor: RecordingCursorMode = .show,
        cursorScale: Double = 1,
        clicks: ClickVisualizationStyle? = ClickVisualizationStyle(),
        keysVisible: Bool = false,
        keysShortcutsOnly: Bool = false,
        keyTheme: KeyDisplayTheme = .dark,
        camera: CameraEditDecision? = nil,
        micGain: Double = 1,
        systemGain: Double = 1,
        monoMix: Bool = false
    ) {
        self.cursor = cursor
        self.cursorScale = cursorScale
        self.clicks = clicks
        self.keysVisible = keysVisible
        self.keysShortcutsOnly = keysShortcutsOnly
        self.keyTheme = keyTheme
        self.camera = camera
        self.micGain = micGain
        self.systemGain = systemGain
        self.monoMix = monoMix
    }
}

/// Positioned event journal: the overlay queries for one frame time.
public struct FrameMoment: Sendable {
    public var journal: EventJournal
    public var time: Double

    public init(journal: EventJournal, time: Double) {
        self.journal = journal
        self.time = time
    }
}

/// Frame compositor: screen plus retained-metadata overlays (cursor,
/// clicks, key captions, camera bubble). All geometry is top-left
/// output pixels. Deterministic: the same inputs always render the
/// same frame, which the golden tests pin.
public enum RecordingCompositor {
    /// Click animation window in seconds.
    public static let clickWindow = 0.3
    /// Key caption window in seconds.
    public static let keyWindow = 2.0

    public static func composite(
        screen: CGImage,
        moment: FrameMoment,
        cameraFrame: CGImage?,
        decisions: FlattenedDecisions,
        outputSize: CGSize
    ) -> CGImage? {
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)
        guard
            let space = screen.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: outputWidth, height: outputHeight,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let frame = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        // Work in top-left coordinates throughout.
        context.translateBy(x: 0, y: CGFloat(outputHeight))
        context.scaleBy(x: 1, y: -1)
        // CGContext.draw expects a bottom-left user space; locally un-flip Y
        // so CGImage sources draw upright.
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(outputHeight))
        context.scaleBy(x: 1, y: -1)
        context.draw(screen, in: frame)
        context.restoreGState()
        drawOverlays(
            moment: moment, cameraFrame: cameraFrame, decisions: decisions, in: context, frame: frame)
        return context.makeImage()
    }

    static func drawClick(
        _ click: JournalEvent, style: ClickVisualizationStyle, at outputTime: Double, in context: CGContext
    ) {
        guard let centerX = click.x, let centerY = click.y else {
            return
        }
        let age = outputTime - click.outputTime
        let progress = min(max(age / clickWindow, 0), 1)
        let radius: Double
        let alpha: Double
        if style.animate {
            radius = style.diameter / 2 + progress * style.diameter
            alpha = 1 - progress
        } else {
            radius = style.diameter / 2
            alpha = 0.9
        }
        guard alpha > 0.01 else {
            return
        }
        let rect = CGRect(
            x: centerX - radius, y: centerY - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        guard
            let color = CGColor(
                colorSpace: CGColorSpaceCreateDeviceRGB(),
                components: [CGFloat(style.red), CGFloat(style.green), CGFloat(style.blue), CGFloat(alpha)])
        else {
            context.restoreGState()
            return
        }
        if style.filled {
            context.setFillColor(color.copy(alpha: CGFloat(alpha * 0.35)) ?? color)
            context.fillEllipse(in: rect)
        }
        context.setStrokeColor(color)
        context.setLineWidth(3)
        context.strokeEllipse(in: rect)
        context.restoreGState()
    }

    static func drawCursor(_ cursor: JournalEvent, scale: Double, in context: CGContext) {
        guard let tipX = cursor.x, let tipY = cursor.y else {
            return
        }
        // Stock arrow (24×24 design, hotspot at the tip). Appearance
        // capture stays an S1 gap; the journal's appearance ID selects
        // the rendering once proven.
        let size = 24 * max(scale, 0.25)
        let tip = CGPoint(x: tipX, y: tipY)
        let path = CGMutablePath()
        let points = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 17), CGPoint(x: 4.5, y: 13),
            CGPoint(x: 7, y: 18.5), CGPoint(x: 9.5, y: 17.5), CGPoint(x: 7, y: 12),
            CGPoint(x: 11.5, y: 12),
        ]
        for (index, point) in points.enumerated() {
            let scaled = CGPoint(x: tip.x + point.x / 24 * size, y: tip.y + point.y / 24 * size)
            if index == 0 {
                path.move(to: scaled)
            } else {
                path.addLine(to: scaled)
            }
        }
        path.closeSubpath()
        context.saveGState()
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(max(1, size / 24 * 1.5))
        context.setLineJoin(.round)
        context.addPath(path)
        context.drawPath(using: .fillStroke)
        context.restoreGState()
    }

    static func drawKeyCaption(
        _ labels: [String], theme: KeyDisplayTheme, in context: CGContext, frame: CGRect
    ) {
        let shown = labels.suffix(4).joined(separator: "  ")
        let fontSize: CGFloat = 15
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let textColor =
            theme == .light
            ? CGColor(gray: 0.08, alpha: 1)
            : CGColor(gray: 1, alpha: 1)
        let pillColor =
            theme == .light
            ? CGColor(gray: 0.96, alpha: 0.92)
            : CGColor(gray: 0, alpha: 0.78)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: textColor,
        ]
        let line = CTLineCreateWithAttributedString(
            CFAttributedStringCreate(nil, shown as CFString, attributes as CFDictionary))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let padding: CGFloat = 12
        let barHeight = ascent + descent + padding * 2
        let barWidth = textWidth + padding * 2
        let bar = CGRect(
            x: (frame.width - barWidth) / 2, y: frame.height - barHeight - 24,
            width: barWidth, height: barHeight)
        context.saveGState()
        context.setFillColor(pillColor)
        let barPath = CGPath(
            roundedRect: bar, cornerWidth: 10, cornerHeight: 10, transform: nil)
        context.addPath(barPath)
        context.fillPath()
        // Flipped CTM plus a vertical text-matrix flip yields
        // top-left text coordinates with the position on the baseline.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.setFillColor(textColor)
        context.textPosition = CGPoint(x: bar.minX + padding, y: bar.minY + padding + ascent)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
