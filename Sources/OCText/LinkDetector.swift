import Foundation

/// A link found in recognized text.
public struct DetectedLink: Sendable, Equatable {
    public var url: URL
    public var range: Range<String.Index>

    public init(url: URL, range: Range<String.Index>) {
        self.url = url
        self.range = range
    }
}

/// Finds links in recognized text with NSDataDetector. Detection is
/// pure string processing; opening a link is an explicit user action
/// in the UI layer, never a side effect of recognition.
public enum LinkDetector: Sendable {
    public static func detect(in text: String) -> [DetectedLink] {
        guard !text.isEmpty else {
            return []
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector.matches(in: text, options: [], range: fullRange).compactMap { match in
            guard let url = match.url, let range = Range(match.range, in: text) else {
                return nil
            }
            return DetectedLink(url: url, range: range)
        }
    }
}
