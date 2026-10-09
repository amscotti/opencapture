import CoreGraphics
import Foundation

/// Alignment guides: when a moved object edge/center comes within the
/// snap threshold of the canvas center, a canvas edge, or another
/// object's edge/center, snap to it and report the guide lines.
/// A guide line's direction: vertical lines mark x positions,
/// horizontal lines mark y positions.
public enum GuideOrientation: Sendable, Equatable {
    case vertical
    case horizontal
}

public enum AlignmentGuides {
    public struct Guide: Sendable, Equatable {
        /// Canvas coordinate of the guide line.
        public var position: Double
        public var orientation: GuideOrientation

        public init(position: Double, orientation: GuideOrientation) {
            self.position = position
            self.orientation = orientation
        }
    }

    public struct SnapResult: Sendable, Equatable {
        /// Adjusted origin for the moving rect.
        public var origin: CGPoint
        public var guides: [Guide]

        public init(origin: CGPoint, guides: [Guide]) {
            self.origin = origin
            self.guides = guides
        }
    }

    /// Snaps `moving` (candidate origin + size) against `canvas` and
    /// `others`. Pure and deterministic for tests.
    public static func snap(
        origin: CGPoint, size: CGSize, canvas: CGRect, others: [CGRect], threshold: Double = 4
    ) -> SnapResult {
        let moving = CGRect(origin: origin, size: size)
        let verticalTargets = targets(
            for: canvas.minX, mid: canvas.midX, max: canvas.maxX,
            others: others.map {
                [$0.minX, $0.midX, $0.maxX]
            }.flatMap { $0 })
        let horizontalTargets = targets(
            for: canvas.minY, mid: canvas.midY, max: canvas.maxY,
            others: others.map {
                [$0.minY, $0.midY, $0.maxY]
            }.flatMap { $0 })
        let (snappedX, verticalGuide) = snapAxis(
            edges: [moving.minX, moving.midX, moving.maxX],
            origin: origin.x, targets: verticalTargets, threshold: threshold)
        let (snappedY, horizontalGuide) = snapAxis(
            edges: [moving.minY, moving.midY, moving.maxY],
            origin: origin.y, targets: horizontalTargets, threshold: threshold)
        var guides: [Guide] = []
        if let verticalGuide {
            guides.append(Guide(position: verticalGuide, orientation: .vertical))
        }
        if let horizontalGuide {
            guides.append(Guide(position: horizontalGuide, orientation: .horizontal))
        }
        return SnapResult(origin: CGPoint(x: snappedX, y: snappedY), guides: guides)
    }

    private static func targets(for min: CGFloat, mid: CGFloat, max: CGFloat, others: [CGFloat]) -> [CGFloat] {
        [min, mid, max] + others
    }

    private static func snapAxis(
        edges: [CGFloat], origin: CGFloat, targets: [CGFloat], threshold: Double
    ) -> (CGFloat, Double?) {
        var best: (delta: CGFloat, target: CGFloat)?
        for edge in edges {
            for target in targets {
                let delta = target - edge
                if abs(delta) <= CGFloat(threshold),
                    best == nil || abs(delta) < abs(best?.delta ?? .greatestFiniteMagnitude)
                {
                    best = (delta, target)
                }
            }
        }
        guard let best else {
            return (origin, nil)
        }
        return (origin + best.delta, Double(best.target))
    }
}

/// Canvas display policy for very large documents: the interactive
/// preview may scale down past the threshold, while export always uses
/// full resolution. The canvas shows a "preview scaled" indicator
/// whenever the factor drops below 1.
public enum DisplayProxy {
    /// Longest side (pixels) shown at full resolution.
    public static let fullResolutionLimit = 8192.0

    public struct Policy: Sendable, Equatable {
        /// Display scale applied to the full render.
        public var scale: Double
        public var isScaled: Bool { scale < 1 }

        public init(scale: Double) {
            self.scale = scale
        }
    }

    public static func policy(imageSize: CGSize) -> Policy {
        let longest = max(imageSize.width, imageSize.height)
        guard longest > fullResolutionLimit else {
            return Policy(scale: 1)
        }
        return Policy(scale: fullResolutionLimit / longest)
    }
}
