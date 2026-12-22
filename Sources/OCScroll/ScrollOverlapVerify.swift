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
        // Every drift compares the same interior domain. Dropping different
        // edge pixels per candidate rewards shifts that merely hide borders.
        let inset = min(max(limits.maxDriftPixels, sample.selectionInset), max((width - 1) / 2, 0))
        let scanStart = inset
        let scanEnd = width - inset
        guard scanStart < scanEnd else {
            return Double.infinity
        }
        let colStart: Int
        let colEnd: Int
        if let half = sample.half {
            let mid = width / 2
            if half == 0 {
                colStart = scanStart
                colEnd = min(scanEnd, mid)
            } else {
                let offset = max(0, mid - scanStart)
                let steps = (offset + sample.columnStride - 1) / sample.columnStride
                colStart = scanStart + steps * sample.columnStride
                colEnd = scanEnd
            }
        } else {
            colStart = scanStart
            colEnd = scanEnd
        }
        guard colStart < colEnd else {
            return Double.infinity
        }
        let prevBase = prevPlane.height - overlap
        let rowStart = max(rowRange?.lowerBound ?? 0, sample.selectionInset)
        let rowEnd = min(rowRange?.upperBound ?? overlap, overlap - sample.selectionInset)
        guard rowStart < rowEnd else {
            return Double.infinity
        }
        let strideX = sample.columnStride
        let strideY = sample.rowStride
        let ceiling = sample.ceiling
        let guaranteedInBounds = colStart + drift >= 0 && colEnd - 1 + drift < width
        var sum = 0
        var count = 0
        prevPlane.pixels.withUnsafeBufferPointer { prevBuf in
            nextPlane.pixels.withUnsafeBufferPointer { nextBuf in
                guard let prevPtr = prevBuf.baseAddress, let nextPtr = nextBuf.baseAddress else {
                    return
                }
                var row = rowStart
                while row < rowEnd {
                    let prevRowOffset = (prevBase + row) * width
                    let nextRowOffset = (sticky + row) * width + drift
                    if guaranteedInBounds {
                        var column = colStart
                        while column < colEnd {
                            let first = Int(prevPtr[prevRowOffset + column])
                            let second = Int(nextPtr[nextRowOffset + column])
                            sum += first > second ? first - second : second - first
                            count += 1
                            column += strideX
                        }
                    } else {
                        var column = colStart
                        while column < colEnd {
                            let paired = column + drift
                            if paired >= 0, paired < width {
                                let first = Int(prevPtr[prevRowOffset + column])
                                let second = Int(nextPtr[nextRowOffset + column])
                                sum += first > second ? first - second : second - first
                                count += 1
                            }
                            column += strideX
                        }
                    }
                    if count > 64, Double(sum) / Double(count) > ceiling {
                        count = -1
                        return
                    }
                    row += strideY
                }
            }
        }
        guard count > 0 else {
            return Double.infinity
        }
        return Double(sum) / Double(count)
    }

    private func horizontalStripScore(
        overlap: Int, sticky: Int, drift: Int, sample: StripSample, rowRange: Range<Int>? = nil
    ) -> Double {
        let width = prevPlane.width
        let height = prevPlane.height
        let inset = min(max(limits.maxDriftPixels, sample.selectionInset), max((height - 1) / 2, 0))
        let scanStart = inset
        let scanEnd = height - inset
        guard scanStart < scanEnd else {
            return Double.infinity
        }
        let rowStart: Int
        let rowEnd: Int
        if let half = sample.half {
            let mid = height / 2
            if half == 0 {
                rowStart = scanStart
                rowEnd = min(scanEnd, mid)
            } else {
                let offset = max(0, mid - scanStart)
                let steps = (offset + sample.columnStride - 1) / sample.columnStride
                rowStart = scanStart + steps * sample.columnStride
                rowEnd = scanEnd
            }
        } else {
            rowStart = scanStart
            rowEnd = scanEnd
        }
        guard rowStart < rowEnd else {
            return Double.infinity
        }
        let prevBase = width - overlap
        let colStart = max(rowRange?.lowerBound ?? 0, sample.selectionInset)
        let colEnd = min(rowRange?.upperBound ?? overlap, overlap - sample.selectionInset)
        guard colStart < colEnd else {
            return Double.infinity
        }
        let strideRow = sample.columnStride
        let strideCol = sample.rowStride
        let ceiling = sample.ceiling
        let guaranteedInBounds = rowStart + drift >= 0 && rowEnd - 1 + drift < height
        var sum = 0
        var count = 0
        prevPlane.pixels.withUnsafeBufferPointer { prevBuf in
            nextPlane.pixels.withUnsafeBufferPointer { nextBuf in
                guard let prevPtr = prevBuf.baseAddress, let nextPtr = nextBuf.baseAddress else {
                    return
                }
                var column = colStart
                while column < colEnd {
                    let prevCol = prevBase + column
                    let nextCol = sticky + column
                    if guaranteedInBounds {
                        var row = rowStart
                        while row < rowEnd {
                            let first = Int(prevPtr[row * width + prevCol])
                            let second = Int(nextPtr[(row + drift) * width + nextCol])
                            sum += first > second ? first - second : second - first
                            count += 1
                            row += strideRow
                        }
                    } else {
                        var row = rowStart
                        while row < rowEnd {
                            let paired = row + drift
                            if paired >= 0, paired < height {
                                let first = Int(prevPtr[row * width + prevCol])
                                let second = Int(nextPtr[paired * width + nextCol])
                                sum += first > second ? first - second : second - first
                                count += 1
                            }
                            row += strideRow
                        }
                    }
                    if count > 64, Double(sum) / Double(count) > ceiling {
                        count = -1
                        return
                    }
                    column += strideCol
                }
            }
        }
        guard count > 0 else {
            return Double.infinity
        }
        return Double(sum) / Double(count)
    }
}
