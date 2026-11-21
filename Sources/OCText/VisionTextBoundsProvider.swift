import CoreGraphics
import Foundation
import OCCore
import Vision

/// Vision-backed text-bound detection. Uses the default recognition
/// revision of the running OS and records the resolved revision in
/// every result so the test record pins what actually ran.
public struct VisionTextBoundsProvider: TextBoundsProvider, Sendable {
    public init() {}

    public func detectBounds(in image: CGImage, sourceRevision: UInt64) async throws -> TextBoundsResult {
        try await VisionOperationQueue.perform { try detectSynchronously(in: image, sourceRevision: sourceRevision) }
    }

    private func detectSynchronously(in image: CGImage, sourceRevision: UInt64) throws -> TextBoundsResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        // Bounds only: recognition strings are incidental at this layer.
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCError(
                code: .textRecognitionUnavailable,
                details: ["underlying": String(describing: error)])
        }
        let width = Double(image.width)
        let height = Double(image.height)
        let observations = request.results ?? []
        let bounds = observations.map { observation -> TextBound in
            // Vision boxes are bottom-left normalized; the contract is
            // top-left pixels.
            let box = observation.boundingBox
            let left = box.minX * width
            let boxHeight = box.height * height
            let top = height - box.maxY * height
            let rect = CodableRect(x: left, y: top, width: box.width * width, height: boxHeight)
            let candidate = observation.topCandidates(1).first
            return TextBound(rect: rect, lineHeight: boxHeight, text: candidate?.string)
        }
        return TextBoundsResult(bounds: bounds, sourceRevision: sourceRevision, requestRevision: request.revision)
    }
}

/// Supported recognition languages for the default request revision on
/// this OS. Full OCR workflows arrive later; this documents the tested
/// surface for the highlighter's detection path.
public enum VisionCapabilities {
    public static func supportedRecognitionLanguages() throws -> [String] {
        try VisionOperationQueue.metadata {
            let probe = VNRecognizeTextRequest()
            probe.revision = VisionTextRecognizer.requestRevision
            probe.recognitionLevel = .fast
            return try probe.supportedRecognitionLanguages()
        }
    }
}
