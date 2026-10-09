import AppKit
import Foundation
import OCCore
import OCExport
import OCPlatform
import TestSupport
import Testing
import UniformTypeIdentifiers

@testable import OCUIOverlay

@Suite @MainActor struct QAODragPayloadTests {
    private func item() throws -> QAOItem {
        let pixels = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 32))
        let encoded = try ImageEncoder.encode(pixels, format: .jpeg, quality: 1)
        return QAOItem(
            kind: .area, thumbnail: NSImage(cgImage: pixels, size: NSSize(width: 64, height: 32)),
            fullImage: pixels, pixelSize: CGSize(width: 64, height: 32), byteCount: encoded.byteCount,
            filename: "Capture.jpeg", prepared: PreparedImage(encoded: encoded, filename: "Capture.jpeg"),
            scale: .retina)
    }

    @Test func imageDragCapturesItsExactEncodingWithoutAStagedFile() throws {
        let model = QAOModel()
        let original = try item()
        model.insert(original)
        let transfer = try #require(
            model.prepareDrag(id: original.id) { _ in
                Issue.record("QAO-03: encoded image drags need no file staging")
                return nil
            })
        let replacement = try #require(SyntheticCaptureImage.quadrantCard(width: 32, height: 64))
        let encoded = try ImageEncoder.encode(replacement, format: .png, quality: 1)
        model.replaceImage(
            id: original.id, fullImage: replacement, thumbnail: original.thumbnail,
            prepared: PreparedImage(encoded: encoded, filename: "Changed.png"), scale: .retina)
        let provider = transfer.makePasteboardWriter()
        #expect(provider.fileType == UTType.jpeg.identifier)
        let data = try #require(provider.pasteboardPropertyList(forType: .init(UTType.jpeg.identifier)) as? Data)
        #expect(
            data == original.prepared.encoded.data, "IO-02: a later edit cannot change an in-flight flattened revision")
        let decoded = try #require(
            ImageEncoder.decode(EncodedImage(data: data, format: .jpeg, pixelWidth: 64, pixelHeight: 32)))
        #expect(decoded.width == 64 && decoded.height == 32)
        transfer.finishDragging()
    }

    @Test func missingMovieThrowsInsteadOfExportingItsPosterAndReleasesTimerOwnership() throws {
        let model = QAOModel()
        model.autoCloseSeconds = 2
        var movie = try item()
        movie.kind = .record
        movie.filename = "Missing.mp4"
        movie.movie = QAOMovie(durationSeconds: 1)
        model.insert(movie)
        do {
            _ = try model.prepareDrag(id: movie.id) { _ in nil }
            Issue.record("REC-15: a missing movie must not drag its JPEG poster")
        } catch let error as OCError {
            #expect(error.code == .fileNotFound)
        }
        model.closeExpired(now: Date().addingTimeInterval(4))
        #expect(model.items.isEmpty, "Failed preparation must release its drag/timer token")
    }
}
