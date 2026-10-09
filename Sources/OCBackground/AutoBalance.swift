import CoreGraphics
import Foundation
import OCCore

/// Auto Balance: one deterministic content-bounds and margin algorithm.
/// Given the opaque bounds of the content inside its own bitmap, it
/// centers the *visible* content (not the transparent bitmap) with
/// optically pleasing margins:
///
/// - Horizontal: exact centering of the opaque bounds.
/// - Vertical: optical centering — the opaque center sits 2% of the
///   canvas height above the geometric center, which reads as centered
///   to the eye.
/// - Padding suggestion: 12% of the smaller opaque dimension, clamped
///   to 16…160 px. The user value is never overwritten without the
///   one-click action.
public enum AutoBalance {
    /// Fraction of canvas height the optical center rises above the
    /// geometric center.
    public static let opticalLiftFraction = 0.02
    public static let paddingFraction = 0.12
    public static let minimumPadding = 16.0
    public static let maximumPadding = 160.0

    public struct Suggestion: Sendable, Equatable {
        /// Origin where the content bitmap should sit so its opaque
        /// region lands optically centered (top-left-origin canvas px).
        public var contentOrigin: CGPoint
        public var suggestedPadding: Double

        public init(contentOrigin: CGPoint, suggestedPadding: Double) {
            self.contentOrigin = contentOrigin
            self.suggestedPadding = suggestedPadding
        }
    }

    /// Balances `opaqueBounds` (in content-bitmap coordinates) on a
    /// canvas of `canvasSize` for content of `contentSize`. Pass the
    /// full bitmap rect when the content has no transparency.
    public static func suggest(
        opaqueBounds: CGRect, contentSize: CGSize, canvasSize: CGSize
    ) -> Suggestion {
        let opaqueCenter = CGPoint(x: opaqueBounds.midX, y: opaqueBounds.midY)
        let targetCenter = CGPoint(
            x: canvasSize.width / 2,
            y: canvasSize.height / 2 - canvasSize.height * CGFloat(opticalLiftFraction))
        let origin = CGPoint(
            x: (targetCenter.x - opaqueCenter.x).rounded(),
            y: (targetCenter.y - opaqueCenter.y).rounded())
        let smaller = min(opaqueBounds.width, opaqueBounds.height)
        let padding = (smaller * CGFloat(paddingFraction)).rounded()
        let clamped = min(max(padding, CGFloat(minimumPadding)), CGFloat(maximumPadding))
        return Suggestion(contentOrigin: origin, suggestedPadding: Double(clamped))
    }

    /// Applies the same optical-placement policy used by fixtures after
    /// resolving the new padding and aspect ratio (BGT-02).
    public static func balancedStyle(
        _ original: BackgroundStyle, opaqueBounds: CGRect, contentSize: CGSize
    ) -> BackgroundStyle {
        var style = original
        style.contentOffsetX = nil
        style.contentOffsetY = nil
        style.alignment = .center
        let preliminary = BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        style.padding =
            suggest(
                opaqueBounds: opaqueBounds, contentSize: contentSize,
                canvasSize: preliminary.canvasSize
            ).suggestedPadding
        let centered = BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        let suggestion = suggest(
            opaqueBounds: opaqueBounds, contentSize: contentSize, canvasSize: centered.canvasSize)
        style.contentOffsetX = Double(suggestion.contentOrigin.x - centered.contentOrigin.x)
        style.contentOffsetY = Double(suggestion.contentOrigin.y - centered.contentOrigin.y)
        return style
    }
}

/// Alpha-coverage analysis backing Auto Balance's content bounds.
public enum OpaqueBounds {
    /// Tight bounding box of pixels with alpha above `threshold`
    /// (top-left-origin bitmap coordinates). Returns nil when no pixel
    /// qualifies; callers then fall back to the full bitmap rect.
    public static func of(image: CGImage, threshold: UInt8 = 8) -> CGRect? {
        guard
            let data = image.dataProvider?.data as Data?,
            image.bitsPerComponent == 8,
            image.bitsPerPixel == 32
        else {
            return nil
        }
        let width = image.width
        let height = image.height
        let bytesPerRow = image.bytesPerRow
        guard let layout = BitmapByteLayout.rgba32(alphaInfo: image.alphaInfo, bitmapInfo: image.bitmapInfo) else {
            return nil
        }
        guard let alphaOffset = layout.alpha else {
            return CGRect(x: 0, y: 0, width: width, height: height)
        }
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                return
            }
            for row in 0..<height {
                let rowBase = base.advanced(by: row * bytesPerRow)
                for column in 0..<width {
                    let alpha = rowBase.advanced(by: column * 4 + alphaOffset).load(as: UInt8.self)
                    if alpha > threshold {
                        minX = min(minX, column)
                        maxX = max(maxX, column)
                        minY = min(minY, row)
                        maxY = max(maxY, row)
                    }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else {
            return nil
        }
        return CGRect(
            x: minX, y: minY,
            width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
