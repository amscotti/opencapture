import CoreGraphics
import CoreImage
import Foundation
import OCBackground

/// Cached static background fill + offscreen-cast drop shadow layer +
/// optional rounded-corner alpha mask, keyed by `(contentSize, style)`
/// so gradients, waves, and Gaussian blurs render once per session.
final class BackgroundLayerCache: @unchecked Sendable {
    static let shared = BackgroundLayerCache(observeMemoryPressure: true)

    struct Key: Hashable {
        let width: Int
        let height: Int
        let style: BackgroundStyle
        let assetID: ObjectIdentifier?
    }

    final class Entry: @unchecked Sendable {
        let key: Key
        let layout: BackgroundLayout
        let canvasWidth: Int
        let canvasHeight: Int
        let staticCG: CGImage
        let staticCI: CIImage
        let cornerMaskCI: CIImage?

        init(
            key: Key, layout: BackgroundLayout, canvasWidth: Int, canvasHeight: Int,
            staticCG: CGImage, cornerMaskCI: CIImage?
        ) {
            self.key = key
            self.layout = layout
            self.canvasWidth = canvasWidth
            self.canvasHeight = canvasHeight
            self.staticCG = staticCG
            self.staticCI = CIImage(cgImage: staticCG)
            self.cornerMaskCI = cornerMaskCI
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let capacity = 4
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    init(observeMemoryPressure: Bool = false) {
        guard observeMemoryPressure else { return }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.removeAll()
        }
        source.resume()
        self.memoryPressureSource = source
    }

    deinit {
        memoryPressureSource?.cancel()
    }

    var count: Int {
        lock.withLock { entries.count }
    }

    var isEmpty: Bool {
        lock.withLock { entries.isEmpty }
    }

    func removeAll() {
        lock.withLock { entries.removeAll() }
    }

    func layer(
        contentWidth: Int,
        contentHeight: Int,
        style: BackgroundStyle,
        assets: [String: CGImage] = [:]
    ) -> Entry? {
        let assetID: ObjectIdentifier?
        if case .customImage(let assetName) = style.fill, let image = assets[assetName] {
            assetID = ObjectIdentifier(image)
        } else {
            assetID = nil
        }
        let key = Key(width: contentWidth, height: contentHeight, style: style, assetID: assetID)
        if let hit = lock.withLock({ () -> Entry? in
            guard let index = entries.firstIndex(where: { $0.key == key }) else {
                return nil
            }
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry
        }) {
            return hit
        }
        guard let built = Self.build(key: key, assets: assets) else {
            return nil
        }
        lock.withLock {
            entries.removeAll { $0.key == key }
            entries.append(built)
            if entries.count > capacity {
                entries.removeFirst(entries.count - capacity)
            }
        }
        return built
    }

    private static func build(key: Key, assets: [String: CGImage]) -> Entry? {
        let contentSize = CGSize(width: key.width, height: key.height)
        let style = key.style
        let layout = BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        let canvasW = Int(layout.canvasSize.width.rounded(.up))
        let canvasH = Int(layout.canvasSize.height.rounded(.up))
        guard
            canvasW > 0, canvasH > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let fillOnly = BackgroundRenderer.renderBackgroundLayer(
                canvasSize: layout.canvasSize, style: style, colorSpace: space,
                assets: { assets[$0] })
        else {
            return nil
        }
        let staticCG: CGImage
        if style.shadowOpacity > 0, style.shadowRadius > 0 {
            guard
                let context = CGContext(
                    data: nil, width: canvasW, height: canvasH,
                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else {
                return nil
            }
            context.draw(fillOnly, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
            let contentRect = CGRect(origin: layout.contentOrigin, size: contentSize)
            let flipped = CGRect(
                x: contentRect.minX, y: layout.canvasSize.height - contentRect.maxY,
                width: contentRect.width, height: contentRect.height)
            drawOffscreenShadow(style: style, flipped: flipped, in: context)
            guard let rendered = context.makeImage() else {
                return nil
            }
            staticCG = rendered
        } else {
            staticCG = fillOnly
        }
        let maskCI = buildCornerMask(
            width: key.width, height: key.height, cornerRadius: style.contentCornerRadius, space: space)
        return Entry(
            key: key, layout: layout, canvasWidth: canvasW, canvasHeight: canvasH,
            staticCG: staticCG, cornerMaskCI: maskCI)
    }

    private static func drawOffscreenShadow(style: BackgroundStyle, flipped: CGRect, in context: CGContext) {
        guard style.shadowOpacity > 0, style.shadowRadius > 0 else {
            return
        }
        context.saveGState()
        let offscreenShift: CGFloat = 20_000
        context.setShadow(
            offset: CGSize(width: offscreenShift, height: -CGFloat(style.shadowOffsetY)),
            blur: CGFloat(style.shadowRadius),
            color: CGColor(gray: 0, alpha: CGFloat(style.shadowOpacity)))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        let sourceRect = flipped.offsetBy(dx: -offscreenShift, dy: 0)
        if style.contentCornerRadius > 0 {
            let path = CGPath(
                roundedRect: sourceRect,
                cornerWidth: CGFloat(style.contentCornerRadius),
                cornerHeight: CGFloat(style.contentCornerRadius),
                transform: nil)
            context.addPath(path)
            context.fillPath()
        } else {
            context.fill(sourceRect)
        }
        context.restoreGState()
    }

    private static func buildCornerMask(
        width: Int, height: Int, cornerRadius: Double, space: CGColorSpace
    ) -> CIImage? {
        guard cornerRadius > 0,
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(rect)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        let path = CGPath(
            roundedRect: rect,
            cornerWidth: CGFloat(cornerRadius), cornerHeight: CGFloat(cornerRadius), transform: nil)
        context.addPath(path)
        context.fillPath()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
