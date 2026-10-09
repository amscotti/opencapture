import CoreGraphics
import Foundation
import OCCore
import Vision

/// A machine-readable code found in an image.
public struct DetectedBarcode: Sendable, Equatable {
    public var payload: String
    /// Normalized bounds with a top-left origin, matching text blocks.
    public var bounds: CGRect?
    public var symbology: String

    public init(payload: String, bounds: CGRect?, symbology: String) {
        self.payload = payload
        self.bounds = bounds
        self.symbology = symbology
    }
}

/// Finds machine-readable codes in still images. Text capture offers
/// QR payloads alongside recognized text; detection never opens
/// anything — opening a link is an explicit user action in the UI.
public protocol BarcodeRecognizer: Sendable {
    func recognize(_ image: CGImage) async throws -> [DetectedBarcode]
}

public struct VisionBarcodeRecognizer: BarcodeRecognizer, Sendable {
    /// Pinned Vision request revision (the acceptance baseline).
    public static let requestRevision = VNDetectBarcodesRequestRevision4

    /// Specified symbology set: QR plus the retail/asset 1-D codes
    /// (Code 128/39, EAN-8/13, UPC-E). Anything outside this set is
    /// not detected, by specification rather than by accident.
    public static let symbologies: [VNBarcodeSymbology] = [
        .qr, .code128, .code39, .ean8, .ean13, .upce,
    ]

    public init() {}

    public func recognize(_ image: CGImage) async throws -> [DetectedBarcode] {
        try await VisionOperationQueue.perform { try recognizeSynchronously(image) }
    }

    private func recognizeSynchronously(_ image: CGImage) throws -> [DetectedBarcode] {
        let request = VNDetectBarcodesRequest()
        request.revision = Self.requestRevision
        request.symbologies = Self.symbologies
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCError(
                code: .textRecognitionFailed,
                details: ["underlying": String(describing: error)])
        }
        return (request.results ?? []).compactMap { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else {
                return nil
            }
            let box = observation.boundingBox
            let flipped = CGRect(
                x: box.minX, y: 1 - box.maxY,
                width: box.width, height: box.height)
            return DetectedBarcode(
                payload: payload, bounds: flipped,
                symbology: observation.symbology.rawValue)
        }
    }
}
