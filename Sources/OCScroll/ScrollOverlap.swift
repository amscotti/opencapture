import CoreGraphics
import Foundation

/// One accepted frame-to-frame overlap along the scroll axis.
public struct OverlapMatch: Sendable, Equatable {
    /// Overlap depth in pixels along the axis.
    public var overlapPixels: Int
    /// Leading rows/columns of the new frame skipped as repeated
    /// fixed content (a sticky header). Zero when the frames join
    /// without a repetition.
    public var stickyPixels: Int
    /// Lateral offset of the new frame in pixels (positive shifts the
    /// new frame right/down relative to the previous one).
    public var driftPixels: Int
    /// Whole-overlap agreement (0–1).
    public var agreement: Double
    /// Worse-half agreement (0–1); halves that disagree mean partial
    /// occlusion mid-capture.
    public var halfAgreement: Double

    public init(overlapPixels: Int, stickyPixels: Int, driftPixels: Int, agreement: Double, halfAgreement: Double) {
        self.overlapPixels = overlapPixels
        self.stickyPixels = stickyPixels
        self.driftPixels = driftPixels
        self.agreement = agreement
        self.halfAgreement = halfAgreement
    }
}

/// Overlap search between consecutive scroll frames.
///
/// The 1-D line signature (row means for vertical, column means for
/// horizontal) proposes candidates cheaply; 2-D verification with
/// drift search decides. Ambiguity is judged on 2-D agreement,
/// because 1-D cannot see the spatial detail (line lengths, texture
/// columns) that disambiguates pitch-aligned text. A sticky leading
/// edge (a frozen header repeated in every frame) is an
/// extraordinary claim: it wins only when the plain search fails and
/// the sticky verification beats the best plain verification.
enum ScrollMatchOutcome: Sendable {
    case matched(OverlapMatch)
    case subThreshold
    case none
}

public enum ScrollOverlap {
    /// Finds the overlap of `next` over `previous`, or nil when no
    /// candidate passes the limits. Frames must share dimensions.
    public static func match(
        previous: CGImage, next: CGImage, axis: ScrollAxis, limits: ScrollLimits,
        expectedShiftPixels: Int? = nil
    ) -> OverlapMatch? {
        if case .matched(let match) = matchOutcome(
            previous: previous, next: next, axis: axis, limits: limits,
            expectedShiftPixels: expectedShiftPixels)
        {
            return match
        }
        return nil
    }

    static func matchOutcome(
        previous: CGImage, next: CGImage, axis: ScrollAxis, limits: ScrollLimits,
        expectedShiftPixels: Int? = nil
    ) -> ScrollMatchOutcome {
        guard previous.width == next.width, previous.height == next.height else {
            return .none
        }
        guard let prevPlane = LuminancePlane.make(from: previous),
            let nextPlane = LuminancePlane.make(from: next)
        else {
            return .none
        }
        return matchOutcome(
            prevPlane: prevPlane, nextPlane: nextPlane, axis: axis, limits: limits,
            expectedShiftPixels: expectedShiftPixels)
    }

    static func matchOutcome(
        prevPlane: LuminancePlane, nextPlane: LuminancePlane,
        prevSignal: [Double]? = nil, nextSignal: [Double]? = nil,
        axis: ScrollAxis, limits: ScrollLimits, expectedShiftPixels: Int? = nil
    ) -> ScrollMatchOutcome {
        guard prevPlane.width == nextPlane.width, prevPlane.height == nextPlane.height else {
            return .none
        }
        let length = axis == .vertical ? prevPlane.height : prevPlane.width
        guard length - limits.minNewContentPixels >= limits.minOverlapPixels else {
            return .none
        }
        let search = OverlapSearch(
            prevPlane: prevPlane, nextPlane: nextPlane,
            prevSignal: prevSignal, nextSignal: nextSignal,
            axis: axis, limits: limits, expectedShiftPixels: expectedShiftPixels, length: length)
        return search.outcome()
    }
}

/// One 2-D-verified candidate.
struct VerifiedCandidate {
    var overlap: Int
    var sticky: Int
    var drift: Int
    var agreement: Double
    var halfAgreement: Double
}

/// Coarse-to-fine overlap search state.
struct OverlapSearch {
    var prevPlane: LuminancePlane
    var nextPlane: LuminancePlane
    var axis: ScrollAxis
    var limits: ScrollLimits
    var expectedShiftPixels: Int?
    var length: Int
    var prevSignal: [Double]
    var nextSignal: [Double]

    init(
        prevPlane: LuminancePlane,
        nextPlane: LuminancePlane,
        prevSignal: [Double]? = nil,
        nextSignal: [Double]? = nil,
        axis: ScrollAxis,
        limits: ScrollLimits,
        expectedShiftPixels: Int?,
        length: Int
    ) {
        self.prevPlane = prevPlane
        self.nextPlane = nextPlane
        self.axis = axis
        self.limits = limits
        self.expectedShiftPixels = expectedShiftPixels
        self.length = length
        self.prevSignal = prevSignal ?? prevPlane.signal(axis: axis)
        self.nextSignal = nextSignal ?? nextPlane.signal(axis: axis)
    }

    func outcome() -> ScrollMatchOutcome {
        let plain = verifyPass(sticky: 0)
        // Check genuine tiny plain shifts (0 < shift < minNewContentPixels)
        // so a sub-threshold end-of-page scroll cannot lose to a weaker
        // plain or sticky match that duplicates trailing rows.
        let subThreshold = bestSubThresholdPlain()
        let selectedPlain = select(candidates: plain, sticky: 0)
        if let winner = selectedPlain,
            subThreshold.map({ winner.agreement >= $0.agreement + limits.stickyWinMargin }) ?? true,
            let fine = finalize(winner)
        {
            return .matched(fine)
        }
        let plainBest = max(plain.map { $0.agreement }.max() ?? 0, subThreshold?.agreement ?? 0)
        if let sticky = selectSticky(plainBest: plainBest), let fine = finalize(sticky) {
            return .matched(fine)
        }
        return subThreshold != nil ? .subThreshold : .none
    }

    private func bestSubThresholdPlain() -> VerifiedCandidate? {
        guard limits.minNewContentPixels > 1 else {
            return nil
        }
        let lower = max(limits.minOverlapPixels, length - limits.minNewContentPixels + 1)
        let upper = length - 1
        guard lower <= upper else {
            return nil
        }
        let ceiling = (1 - limits.minAgreement) * 255
        var bestCoarse: CoarseScore?
        for overlap in lower...upper {
            let score = signatureScore(
                prevSignal: prevSignal, nextSignal: nextSignal,
                overlap: overlap, sticky: 0, ceiling: ceiling)
            if score <= ceiling, score < (bestCoarse?.score ?? Double.infinity) {
                bestCoarse = CoarseScore(overlap: overlap, score: score)
            }
        }
        guard let candidate = bestCoarse,
            let verified = verify(overlap: candidate.overlap, sticky: 0, minNewContent: 1),
            verified.agreement >= limits.minAgreement,
            hasTexture(overlap: verified.overlap)
        else {
            return nil
        }
        return verified
    }

    // MARK: - Selection

    /// Selects the plain winner, or nil when nothing verifies (with
    /// an expected shift, near-ties break toward expectation; without
    /// one, near-ties are ambiguity).
    private func select(candidates: [VerifiedCandidate], sticky: Int) -> VerifiedCandidate? {
        let passing = candidates.filter { $0.agreement >= limits.minAgreement }
        guard let best = passing.max(by: { $0.agreement < $1.agreement }) else {
            return nil
        }
        if let expected = expectedShiftPixels {
            return tieBreak(passing: passing, best: best, expectedShift: expected)
        }
        let runnerUp = passing.filter { abs($0.overlap - best.overlap) > 8 }.max(by: {
            $0.agreement < $1.agreement
        })
        if let runnerUp, best.agreement - runnerUp.agreement < limits.ambiguityMargin {
            return nil
        }
        guard hasTexture(overlap: best.overlap) else {
            return nil
        }
        return best
    }

    /// Breaks near-ties toward the expected shift. Candidates within
    /// half the ambiguity margin of the best agreement are considered
    /// tied; the tie closest to expectation wins.
    private func tieBreak(passing: [VerifiedCandidate], best: VerifiedCandidate, expectedShift: Int)
        -> VerifiedCandidate
    {
        let band = limits.ambiguityMargin / 2
        let tied = passing.filter { best.agreement - $0.agreement <= band }
        return
            tied.min {
                abs(shift(of: $0) - expectedShift) < abs(shift(of: $1) - expectedShift)
            } ?? best
    }

    private func shift(of candidate: VerifiedCandidate) -> Int {
        length - candidate.sticky - candidate.overlap
    }

    /// Selects the sticky winner across every searched offset. The
    /// sticky verification must beat the best plain verification by
    /// the sticky margin; matching plain is not enough to claim a
    /// repeated leading edge.
    private func selectSticky(plainBest: Double) -> VerifiedCandidate? {
        // Agreement is bounded above by 1.0, so skip the entire sticky
        // sweep when no contender can clear the win margin.
        if plainBest + limits.stickyWinMargin > 1.0 + 1e-12 {
            return nil
        }
        let cap = min(limits.maxStickyPixels, length / 4)
        var contenders: [VerifiedCandidate] = []
        var sticky = 8
        while sticky <= cap {
            contenders.append(contentsOf: verifyPass(sticky: sticky))
            sticky += 8
        }
        let passing = contenders.filter {
            $0.agreement >= limits.minAgreement && $0.agreement >= plainBest + limits.stickyWinMargin
        }
        guard let best = passing.max(by: { $0.agreement < $1.agreement }) else {
            return nil
        }
        if let expected = expectedShiftPixels {
            return tieBreak(passing: passing, best: best, expectedShift: expected)
        }
        // Competing explanations differ in output: the new-content
        // start (length - sticky - overlap). Grid neighbors that
        // stitch the same pixels are the same answer, not ambiguity.
        let bestShift = length - best.sticky - best.overlap
        let runnerUp = passing.filter {
            abs((length - $0.sticky - $0.overlap) - bestShift) > 8
        }.max(by: { $0.agreement < $1.agreement })
        if let runnerUp, best.agreement - runnerUp.agreement < limits.ambiguityMargin {
            return nil
        }
        guard hasTexture(overlap: best.overlap) else {
            return nil
        }
        return refineSticky(best, cap: cap)
    }

    /// Refines a sticky winner to the exact leading-edge height by
    /// re-verifying the surrounding offsets and keeping the best 2-D
    /// agreement. Ties prefer the original offset.
    private func refineSticky(_ winner: VerifiedCandidate, cap: Int) -> VerifiedCandidate {
        var best = winner
        for sticky in max(8, winner.sticky - 7)...min(cap, winner.sticky + 7) {
            guard sticky != winner.sticky else {
                continue
            }
            if let refined = verify(overlap: winner.overlap, sticky: sticky),
                refined.agreement > best.agreement
            {
                best = refined
            }
        }
        return best
    }

    // MARK: - Passes

    /// One search pass with a fixed sticky prefix: the 1-D signal
    /// proposes (best, separated runner-up, expectation-focused),
    /// and each proposal is 2-D-verified.
    private func verifyPass(sticky: Int) -> [VerifiedCandidate] {
        var proposals: [Int] = []
        let passing = coarsePassing(sticky: sticky)
        guard let best = passing.min(by: { $0.score < $1.score }) else {
            return []
        }
        proposals.append(best.overlap)
        if let runner = passing.filter({ abs($0.overlap - best.overlap) > 8 }).min(by: { $0.score < $1.score }) {
            proposals.append(runner.overlap)
        }
        if let expected = expectedShiftPixels,
            let focused = passing.min(by: {
                (abs((length - sticky - $0.overlap) - expected), $0.score)
                    < (abs((length - sticky - $1.overlap) - expected), $1.score)
            })
        {
            proposals.append(focused.overlap)
        }
        var unique: [Int] = []
        unique.reserveCapacity(proposals.count)
        for proposal in proposals where !unique.contains(proposal) {
            unique.append(proposal)
        }
        unique.sort()
        var verified: [VerifiedCandidate] = []
        for overlap in unique {
            if let candidate = verify(overlap: overlap, sticky: sticky) {
                verified.append(candidate)
            }
        }
        return verified
    }

    /// Finalizes the winner with a full-precision re-verification
    /// (unit drift steps, full rows) so the reported drift and seam
    /// scores are exact, not search-grid artifacts.
    private func finalize(_ winner: VerifiedCandidate) -> OverlapMatch? {
        guard
            let fine = verifyFine(overlap: winner.overlap, sticky: winner.sticky),
            fine.agreement >= limits.minAgreement
        else {
            return nil
        }
        return OverlapMatch(
            overlapPixels: fine.overlap, stickyPixels: fine.sticky, driftPixels: fine.drift,
            agreement: fine.agreement, halfAgreement: fine.halfAgreement)
    }

    // MARK: - 1-D proposals

    private struct CoarseScore {
        var overlap: Int
        var score: Double
    }

    /// Scores every overlap depth with the line signature. Cheap, so
    /// every depth is scored: a coarse grid can strand the true
    /// overlap between samples.
    private func coarsePassing(sticky: Int) -> [CoarseScore] {
        let ceiling = (1 - limits.minAgreement) * 255
        let maxOverlap = length - sticky - limits.minNewContentPixels
        guard maxOverlap >= limits.minOverlapPixels else {
            return []
        }
        var passing: [CoarseScore] = []
        var overlap = limits.minOverlapPixels
        while overlap <= maxOverlap {
            let score = signatureScore(
                prevSignal: prevSignal, nextSignal: nextSignal,
                overlap: overlap, sticky: sticky, ceiling: ceiling)
            if score <= ceiling {
                passing.append(CoarseScore(overlap: overlap, score: score))
            }
            overlap += 1
        }
        return passing
    }

    /// Mean absolute line-signature difference for one candidate
    /// overlap past the sticky prefix. Aborts early past `ceiling`
    /// (sustained mismatch only discards losers).
    private func signatureScore(
        prevSignal: [Double], nextSignal: [Double], overlap: Int, sticky: Int, ceiling: Double
    ) -> Double {
        let base = prevSignal.count - overlap
        var sum = 0.0
        for index in 0..<overlap {
            sum += abs(prevSignal[base + index] - nextSignal[sticky + index])
            if sum / Double(index + 1) > ceiling, index > 8 {
                return Double.infinity
            }
        }
        return sum / Double(overlap)
    }

    /// Texture gate: a match over near-uniform signal is
    /// untrustworthy (blank regions align everywhere), so the pass
    /// fails instead of returning a confident-looking mis-stitch.
    private func hasTexture(overlap: Int) -> Bool {
        let base = prevSignal.count - overlap
        var sum = 0.0
        for index in 0..<overlap {
            sum += prevSignal[base + index]
        }
        let mean = sum / Double(overlap)
        var variance = 0.0
        for index in 0..<overlap {
            let delta = prevSignal[base + index] - mean
            variance += delta * delta
        }
        return (variance / Double(overlap)).squareRoot() >= limits.minSignalStddev
    }
}
