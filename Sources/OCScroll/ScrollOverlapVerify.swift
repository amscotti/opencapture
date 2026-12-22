import CoreGraphics
import Foundation

/// Sampling grid shared by the strip scorers: strides, the
/// early-exit ceiling, and the optional half selector for seam
/// scoring.
private struct StripSample {
    var columnStride: Int
    var rowStride: Int
    var ceiling: Double
    var half: Int?
    var selectionInset: Int = 0
}

/// Best grid cell while sweeping overlap depths and drifts.
private struct GridBest {
    var overlap: Int
    var drift: Int
    var score: Double
}

/// 2-D verification for the overlap search: drift search over a
/// small depth window. Selection runs on a strided grid for speed;
/// `verifyFine` re-checks the winner exactly.
extension OverlapSearch {
    func verify(overlap: Int, sticky: Int, minNewContent: Int? = nil) -> VerifiedCandidate? {
        verifyGrid(
            overlap: overlap, sticky: sticky, radius: 2, driftStep: 2, rowStride: 2,
            minNewContent: minNewContent)
    }

    func verifyFine(overlap: Int, sticky: Int, minNewContent: Int? = nil) -> VerifiedCandidate? {
        verifyGrid(
            overlap: overlap, sticky: sticky, radius: 1, driftStep: 1, rowStride: 1,
            minNewContent: minNewContent)
    }

    private func verifyGrid(
        overlap: Int, sticky: Int, radius: Int, driftStep: Int, rowStride: Int,
        minNewContent: Int? = nil
    ) -> VerifiedCandidate? {
        let maxOverlap = length - sticky - (minNewContent ?? limits.minNewContentPixels)
        let columnStride = max(1, (axis == .vertical ? prevPlane.width : prevPlane.height) / 240)
        var best: GridBest?
        let lower = max(limits.minOverlapPixels, overlap - radius)
        let upper = min(maxOverlap, overlap + radius)
        guard lower <= upper else {
            return nil
        }
        for candidate in lower...upper {
            let selectionInset = min(candidate, axis == .vertical ? prevPlane.width : prevPlane.height) / 8
            var drift = -limits.maxDriftPixels
            while drift <= limits.maxDriftPixels {
                let score = stripScore(
                    overlap: candidate, sticky: sticky, drift: drift,
                    sample: StripSample(
                        columnStride: columnStride, rowStride: rowStride,
                        ceiling: best?.score ?? Double.infinity, half: nil, selectionInset: selectionInset))
                let lessDrift =
                    best.map { current in
                        abs(score - current.score) <= 0.000_000_001
                            && (abs(drift), abs(candidate - overlap)) < (
                                abs(current.drift), abs(current.overlap - overlap)
                            )
                    } ?? false
                if score < best?.score ?? Double.infinity || lessDrift {
                    best = GridBest(overlap: candidate, drift: drift, score: score)
                }
                drift += driftStep
            }
        }
        guard let winner = best else {
            return nil
        }
        let sample = StripSample(
            columnStride: columnStride, rowStride: rowStride,
            ceiling: Double.infinity, half: nil)
        // Border chrome can bias alignment. Choose the transform on the
        // interior, then apply every existing quality gate to the full seam.
        let fullScore = stripScore(overlap: winner.overlap, sticky: sticky, drift: winner.drift, sample: sample)
        // Axial thirds gate: systematic mismatch concentrated along
        // the axis (a header diluting a large overlap, a mid-frame
        // banner) must not average out into a passing score.
        guard
            segmentAgreement(
                overlap: winner.overlap, sticky: sticky, drift: winner.drift,
                sample: sample) >= limits.minSegmentAgreement
        else {
            return nil
        }
        let half = halfAgreement(
            overlap: winner.overlap, sticky: sticky, drift: winner.drift,
            sample: sample)
        return VerifiedCandidate(
            overlap: winner.overlap, sticky: sticky, drift: winner.drift,
            agreement: 1 - fullScore / 255, halfAgreement: half)
    }

    /// Worst of three axial thirds' agreement (0–1).
    private func segmentAgreement(overlap: Int, sticky: Int, drift: Int, sample: StripSample) -> Double {
        let third = max(overlap / 3, 1)
        let ranges = [0..<third, third..<(third * 2), (third * 2)..<overlap]
        var worst = 1.0
        for range in ranges {
            let score = stripScore(
                overlap: overlap, sticky: sticky, drift: drift,
                sample: sample, rowRange: range)
            worst = min(worst, 1 - score / 255)
        }
        return worst
    }

    /// Mean absolute pixel difference between the trailing strip of
    /// the previous frame and the leading strip of the next frame
    /// (past its sticky prefix), with lateral `drift` applied.
    /// Early-exits past the sample ceiling.
    private func stripScore(
        overlap: Int, sticky: Int, drift: Int, sample: StripSample, rowRange: Range<Int>? = nil
    ) -> Double {
        if axis == .vertical {
            return verticalStripScore(
                overlap: overlap, sticky: sticky, drift: drift,
                sample: sample, rowRange: rowRange)
        }
        return horizontalStripScore(
            overlap: overlap, sticky: sticky, drift: drift,
            sample: sample, rowRange: rowRange)
    }

    private func halfAgreement(overlap: Int, sticky: Int, drift: Int, sample: StripSample) -> Double {
        var firstSample = sample
        firstSample.half = 0
        var secondSample = sample
        secondSample.half = 1
        let first = stripScore(
            overlap: overlap, sticky: sticky, drift: drift, sample: firstSample)
        let second = stripScore(
            overlap: overlap, sticky: sticky, drift: drift, sample: secondSample)
        return 1 - max(first, second) / 255
    }

    private func verticalStripScore(
        overlap: Int, sticky: Int, drift: Int, sample: StripSample, rowRange: Range<Int>? = nil
    ) -> Double {
        let width = prevPlane.width
        var columns: [Int] = []
        // Every drift compares the same interior domain. Dropping different
        // edge pixels per candidate rewards shifts that merely hide borders.
        let inset = min(max(limits.maxDriftPixels, sample.selectionInset), max((width - 1) / 2, 0))
        var scan = inset
        while scan < width - inset {
            columns.append(scan)
            scan += sample.columnStride
        }
        if let half = sample.half {
            let mid = width / 2
            columns = columns.filter { half == 0 ? $0 < mid : $0 >= mid }
        }
        guard !columns.isEmpty else {
            return Double.infinity
        }
        let prevBase = prevPlane.height - overlap
        var sum = 0.0
        var count = 0
        var row = max(rowRange?.lowerBound ?? 0, sample.selectionInset)
        let rowEnd = min(rowRange?.upperBound ?? overlap, overlap - sample.selectionInset)
        while row < rowEnd {
            for column in columns {
                let paired = column + drift
                guard paired >= 0, paired < width else {
                    continue
                }
                let first = prevPlane.pixels[(prevBase + row) * width + column]
                let second = nextPlane.pixels[(sticky + row) * width + paired]
                sum += Double(first > second ? first - second : second - first)
                count += 1
            }
            if count > 64, sum / Double(count) > sample.ceiling {
                return Double.infinity
            }
            row += sample.rowStride
        }
        guard count > 0 else {
            return Double.infinity
        }
        return sum / Double(count)
    }

    private func horizontalStripScore(
        overlap: Int, sticky: Int, drift: Int, sample: StripSample, rowRange: Range<Int>? = nil
    ) -> Double {
        let width = prevPlane.width
        let height = prevPlane.height
        var rows: [Int] = []
        let inset = min(max(limits.maxDriftPixels, sample.selectionInset), max((height - 1) / 2, 0))
        var scan = inset
        while scan < height - inset {
            rows.append(scan)
            scan += sample.columnStride
        }
        if let half = sample.half {
            let mid = height / 2
            rows = rows.filter { half == 0 ? $0 < mid : $0 >= mid }
        }
        guard !rows.isEmpty else {
            return Double.infinity
        }
        let prevBase = width - overlap
        var sum = 0.0
        var count = 0
        var column = max(rowRange?.lowerBound ?? 0, sample.selectionInset)
        let columnEnd = min(rowRange?.upperBound ?? overlap, overlap - sample.selectionInset)
        while column < columnEnd {
            for row in rows {
                let paired = row + drift
                guard paired >= 0, paired < height else {
                    continue
                }
                let first = prevPlane.pixels[row * width + prevBase + column]
                let second = nextPlane.pixels[paired * width + sticky + column]
                sum += Double(first > second ? first - second : second - first)
                count += 1
            }
            if count > 64, sum / Double(count) > sample.ceiling {
                return Double.infinity
            }
            column += sample.rowStride
        }
        guard count > 0 else {
            return Double.infinity
        }
        return sum / Double(count)
    }
}
