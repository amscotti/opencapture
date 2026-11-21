import CoreGraphics
import Foundation
import OCCore
import Vision

/// Vision-backed text recognition for still images.
///
/// Still-image requests need no user permission; the recognizer never
/// touches the camera. Blocking framework work uses the shared bounded
/// Vision queue rather than the caller's actor/executor.
public struct VisionTextRecognizer: TextRecognizer, Sendable {
    public enum Level: Sendable {
        case accurate
        case fast
    }

    /// Pinned Vision request revision (the acceptance baseline).
    /// Explicit so an OS upgrade cannot silently change recognition
    /// behavior or the supported-language set under the corpus.
    public static let requestRevision = VNRecognizeTextRequestRevision3

    public var level: Level
    /// BCP-47 language tags in preference order. Empty means
    /// automatic detection (the capture default).
    public var languages: [String]
    /// Tried in order when automatic detection reads nothing.
    /// Vision effectively honors only the first listed language, so
    /// one broad list cannot cover CJK: these single-language
    /// retries are bounded (four at most) and skipped where the OS
    /// does not support them. Explicit `languages` never fall back.
    public var fallbackLanguages: [String]
    /// Minimum block confidence kept in the result.
    public var minimumConfidence: Float

    public init(
        level: Level = .accurate,
        languages: [String] = [],
        fallbackLanguages: [String] = ["ja-JP", "zh-Hans", "zh-Hant", "ko-KR"],
        minimumConfidence: Float = 0
    ) {
        self.level = level
        self.languages = languages
        self.fallbackLanguages = fallbackLanguages
        self.minimumConfidence = minimumConfidence
    }

    public func recognize(_ image: CGImage) async throws -> RecognizedText {
        try await VisionOperationQueue.perform { try recognizeSynchronously(image) }
    }

    private func recognizeSynchronously(_ image: CGImage) throws -> RecognizedText {
        let request = VNRecognizeTextRequest()
        request.revision = Self.requestRevision
        request.recognitionLevel = level == .accurate ? .accurate : .fast
        if !languages.isEmpty {
            try Self.validate(languages, for: request)
            return try Self.perform(request, on: image, minimumConfidence: minimumConfidence)
        }
        let automatic = try Self.perform(
            request, on: image, minimumConfidence: minimumConfidence)
        if !automatic.isEmpty {
            return automatic
        }
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        for fallback in fallbackLanguages where supported.contains(fallback) {
            let attempt = VNRecognizeTextRequest()
            attempt.revision = Self.requestRevision
            attempt.recognitionLevel = level == .accurate ? .accurate : .fast
            attempt.recognitionLanguages = [fallback]
            let result = try Self.perform(
                attempt, on: image, minimumConfidence: minimumConfidence)
            if !result.isEmpty {
                return result
            }
        }
        return automatic
    }

    private static func perform(
        _ request: VNRecognizeTextRequest, on image: CGImage, minimumConfidence: Float
    ) throws -> RecognizedText {
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCError(
                code: .textRecognitionFailed,
                details: ["underlying": String(describing: error)])
        }
        let observations = request.results ?? []
        let blocks: [RecognizedTextBlock] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }
            guard candidate.confidence >= minimumConfidence else {
                return nil
            }
            // Vision reports bounds with a bottom-left origin;
            // the engine contract is top-left normalized space.
            let box = observation.boundingBox
            let flipped = CGRect(
                x: box.minX, y: 1 - box.maxY,
                width: box.width, height: box.height)
            return RecognizedTextBlock(
                bounds: flipped, text: candidate.string,
                confidence: candidate.confidence)
        }
        // Reading order: cluster into visual rows relative to each block's
        // line height (so tall scroll canvases don't merge rows and tiny
        // images don't split them), then sort left-to-right within each row.
        return RecognizedText(blocks: Self.readingOrder(blocks))
    }

    /// Orders recognized blocks top-to-bottom by line-height-relative rows,
    /// and left-to-right within each row.
    public static func readingOrder(_ blocks: [RecognizedTextBlock]) -> [RecognizedTextBlock] {
        let ySorted = blocks.sorted {
            if $0.bounds.midY != $1.bounds.midY {
                return $0.bounds.midY < $1.bounds.midY
            }
            return $0.bounds.minX < $1.bounds.minX
        }
        var rows: [[RecognizedTextBlock]] = []
        var rowBounds: [CGRect] = []
        for block in ySorted {
            if let lastRect = rowBounds.last, sameRow(lastRect, block.bounds) {
                rows[rows.count - 1].append(block)
                rowBounds[rowBounds.count - 1] = lastRect.union(block.bounds)
            } else {
                rows.append([block])
                rowBounds.append(block.bounds)
            }
        }
        return rows.flatMap { row in
            row.sorted { $0.bounds.minX < $1.bounds.minX }
        }
    }

    private static func sameRow(_ row: CGRect, _ candidate: CGRect) -> Bool {
        let minHeight = min(row.height, candidate.height)
        guard minHeight > 0 else {
            return row.midY == candidate.midY
        }
        let overlap = min(row.maxY, candidate.maxY) - max(row.minY, candidate.minY)
        return overlap >= minHeight * 0.5
    }

    /// Reports requested languages the running OS cannot recognize
    /// instead of silently reading nothing.
    private static func validate(_ languages: [String], for request: VNRecognizeTextRequest) throws {
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let unknown = languages.filter { !supported.contains($0) }
        guard unknown.isEmpty else {
            throw OCError(
                code: .textLanguageUnsupported,
                details: ["requested": unknown.joined(separator: ",")])
        }
    }
}
