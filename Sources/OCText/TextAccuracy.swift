import CoreGraphics
import Foundation

/// Measures recognition quality against known reference strings.
///
/// The character error rate (CER) is the Levenshtein distance divided
/// by the reference length: 0 is a perfect read, 1 means every
/// character was wrong. The corpus runner renders each reference
/// string to an image, recognizes it, and reports per-string CER so
/// regressions show up as named failures rather than a single number.
public enum TextAccuracy: Sendable {
    /// Character error rate between a reference and a hypothesis.
    /// An empty reference scores 0 only for an empty hypothesis.
    public static func characterErrorRate(reference: String, hypothesis: String) -> Double {
        if reference.isEmpty {
            return hypothesis.isEmpty ? 0 : 1
        }
        if hypothesis.isEmpty {
            return 1
        }
        let lhs = Array(reference)
        let rhs = Array(hypothesis)
        var previous = Array(0...rhs.count)
        var current = Array(repeating: 0, count: rhs.count + 1)
        for row in 1...lhs.count {
            current[0] = row
            for column in 1...rhs.count {
                let substitution = previous[column - 1] + (lhs[row - 1] == rhs[column - 1] ? 0 : 1)
                current[column] = min(previous[column] + 1, current[column - 1] + 1, substitution)
            }
            swap(&previous, &current)
        }
        return Double(previous[rhs.count]) / Double(lhs.count)
    }

    /// Word accuracy: fraction of reference words present in order.
    public static func wordAccuracy(reference: String, hypothesis: String) -> Double {
        let expected = reference.split(separator: " ")
        if expected.isEmpty {
            return hypothesis.trimmingCharacters(in: .whitespaces).isEmpty ? 1 : 0
        }
        let actual = hypothesis.split(separator: " ")
        var matches = 0
        var consumed = 0
        for word in actual where consumed < expected.count {
            if word == expected[consumed] {
                matches += 1
            }
            consumed += 1
        }
        return Double(matches) / Double(expected.count)
    }

    public struct CorpusResult: Sendable {
        public var reference: String
        public var hypothesis: String
        public var errorRate: Double
        /// Recognition wall time for this item, in seconds.
        public var duration: Double

        public init(reference: String, hypothesis: String, errorRate: Double, duration: Double) {
            self.reference = reference
            self.hypothesis = hypothesis
            self.errorRate = errorRate
            self.duration = duration
        }
    }

    /// Renders each reference string, recognizes it, and scores it.
    /// Rendering is injected so tests control fonts and scale. Each
    /// result carries its recognition latency for the test record.
    public static func runCorpus(
        _ references: [String],
        render: @Sendable (String) -> CGImage?,
        recognize: (CGImage) async throws -> RecognizedText
    ) async throws -> [CorpusResult] {
        var results: [CorpusResult] = []
        for reference in references {
            guard let image = render(reference) else {
                continue
            }
            let started = Date()
            let recognized = try await recognize(image)
            let hypothesis = recognized.fullText(keepLineBreaks: false)
            results.append(
                CorpusResult(
                    reference: reference, hypothesis: hypothesis,
                    errorRate: characterErrorRate(reference: reference, hypothesis: hypothesis),
                    duration: Date().timeIntervalSince(started)))
        }
        return results
    }
}
