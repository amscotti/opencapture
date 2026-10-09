import CoreGraphics
import Foundation

/// One recognized line of text with its normalized bounds.
public struct RecognizedTextBlock: Sendable, Equatable {
    /// Bounds in the source image, normalized to unit space with a
    /// top-left origin (flipped from Vision's bottom-left origin).
    public var bounds: CGRect
    public var text: String
    public var confidence: Float

    public init(bounds: CGRect, text: String, confidence: Float) {
        self.bounds = bounds
        self.text = text
        self.confidence = confidence
    }
}

/// The full result of recognizing text in one image.
public struct RecognizedText: Sendable, Equatable {
    public var blocks: [RecognizedTextBlock]
    /// Mean block confidence, or 0 when nothing was recognized.
    public var confidence: Float

    public init(blocks: [RecognizedTextBlock]) {
        self.blocks = blocks
        guard !blocks.isEmpty else {
            self.confidence = 0
            return
        }
        self.confidence = blocks.map(\.confidence).reduce(0, +) / Float(blocks.count)
    }

    public var isEmpty: Bool { blocks.allSatisfy(\.text.isEmpty) }

    /// Reading-order text. Pass `keepLineBreaks: false` to join lines
    /// with spaces for single-line consumers such as search fields.
    public func fullText(keepLineBreaks: Bool) -> String {
        let lines = blocks.map(\.text)
        return keepLineBreaks ? lines.joined(separator: "\n") : lines.joined(separator: " ")
    }
}

/// Recognizes text in still images. Implementations must be safe to
/// call from any thread; each call builds its own request state.
public protocol TextRecognizer: Sendable {
    func recognize(_ image: CGImage) async throws -> RecognizedText
}
