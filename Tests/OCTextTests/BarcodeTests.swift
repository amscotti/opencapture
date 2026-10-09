import CoreGraphics
import CoreImage
import Foundation
import OCText
import Testing

@Suite struct VisionBarcodeRecognizerTests {
    @Test func readsGeneratedQRCode() async throws {
        let payload = "https://example.com/qr-check"
        let image = try #require(Self.qrImage(payload: payload, scale: 8))
        let found = try await VisionBarcodeRecognizer().recognize(image)
        #expect(found.count == 1)
        #expect(found.first?.payload == payload)
    }

    @Test func readsGeneratedCode128() async throws {
        // Exact 1-D payload decode: the retail-barcode half of the
        // QR/barcode contract, generated deterministically like QR.
        let payload = "590123412345"
        let image = try #require(Self.code128Image(payload: payload, scale: 4))
        let found = try await VisionBarcodeRecognizer().recognize(image)
        #expect(found.count == 1)
        #expect(found.first?.payload == payload)
    }

    @Test func specifiedSymbologySetIsPinned() {
        #expect(
            VisionBarcodeRecognizer.symbologies == [
                .qr, .code128, .code39, .ean8, .ean13, .upce,
            ])
    }

    @Test func plainImageHasNoBarcodes() async throws {
        let image = try #require(CorpusRenderer.render("no codes here"))
        let found = try await VisionBarcodeRecognizer().recognize(image)
        #expect(found.isEmpty)
    }

    private static func qrImage(payload: String, scale: CGFloat) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else {
            return nil
        }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        return context.createCGImage(scaled, from: scaled.extent)
    }

    private static func code128Image(payload: String, scale: CGFloat) -> CGImage? {
        guard let filter = CIFilter(name: "CICode128BarcodeGenerator") else {
            return nil
        }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        guard let output = filter.outputImage else {
            return nil
        }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        return context.createCGImage(scaled, from: scaled.extent)
    }
}
