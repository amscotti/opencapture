import AppKit
import Foundation
import OCCore
import OCExport
import OCUIOverlay
import TestSupport
import Testing

@Suite @MainActor struct QAODragLifetimeTests {
    private func item(name: String = "Drag.png") throws -> QAOItem {
        let pixels = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 32))
        let encoded = try ImageEncoder.encode(pixels, format: .png, quality: 1)
        return QAOItem(
            kind: .area, thumbnail: NSImage(cgImage: pixels, size: NSSize(width: 64, height: 32)),
            fullImage: pixels, pixelSize: CGSize(width: 64, height: 32), byteCount: encoded.byteCount,
            filename: name, prepared: PreparedImage(encoded: encoded, filename: name), scale: .retina)
    }

    private func temporaryFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qao-drag-\(UUID().uuidString).png")
        try item().prepared.encoded.data.write(to: url)
        return url
    }

    @Test func dragPausesOnlyItsCardAndResumesRemainingTime() throws {
        let model = QAOModel()
        model.autoCloseSeconds = 3
        let dragged = try item()
        let other = try item(name: "Other.png")
        model.insert(dragged)
        model.insert(other)
        let start = Date()
        let token = try #require(model.beginDrag(id: dragged.id, now: start))
        model.hovering = []
        model.panelKey = false
        model.closeExpired(now: start.addingTimeInterval(10))
        #expect(model.item(id: dragged.id) != nil, "QAO-08: leaving hover during a drag must not expire its card")
        #expect(model.item(id: other.id) == nil, "Unrelated cards keep their own deadlines")
        model.finishDrag(token: token, now: start.addingTimeInterval(10))
        model.closeExpired(now: start.addingTimeInterval(11))
        #expect(model.item(id: dragged.id) != nil, "Finishing a drag preserves the unspent auto-close interval")
        model.closeExpired(now: start.addingTimeInterval(14))
        #expect(model.item(id: dragged.id) == nil)
        model.releaseDrag(token: token, now: start.addingTimeInterval(14))
    }

    @Test func closeAllKeepsFilesUntilTheReceiverReleasesThem() throws {
        let model = QAOModel()
        let dragged = try item()
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        model.onRelease = { released in
            if released.id == dragged.id { try? FileManager.default.removeItem(at: url) }
        }
        model.insert(dragged)
        model.insert(try item(name: "Newest.png"))
        let token = try #require(model.beginDrag(id: dragged.id))
        model.closeAll()
        #expect(model.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path), "QAO-03: close-all cannot delete a pending drop")
        model.finishDrag(token: token)
        #expect(FileManager.default.fileExists(atPath: url.path), "A promised write can follow the pointer drag")
        model.releaseDrag(token: token)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func retentionOverflowKeepsAnInFlightFileWithoutGrowingTheCardStack() throws {
        let model = QAOModel()
        let dragged = try item()
        let url = try temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        model.onRelease = { released in
            if released.id == dragged.id { try? FileManager.default.removeItem(at: url) }
        }
        model.insert(dragged)
        let token = try #require(model.beginDrag(id: dragged.id))
        for index in 0..<QAOModel.maxRetained { model.insert(try item(name: "New-\(index).png")) }
        #expect(model.items.count == QAOModel.maxRetained)
        #expect(model.item(id: dragged.id) == nil)
        #expect(
            FileManager.default.fileExists(atPath: url.path), "QAO-03: bounded card eviction must retain drag files")
        model.releaseDrag(token: token)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func multipleTransfersReleaseCleanupExactlyOnceAfterTheLastReceiver() throws {
        let model = QAOModel()
        let dragged = try item()
        var releases = 0
        model.onRelease = { if $0.id == dragged.id { releases += 1 } }
        model.insert(dragged)
        model.insert(try item(name: "Newest.png"))
        let first = try #require(model.beginDrag(id: dragged.id))
        let second = try #require(model.beginDrag(id: dragged.id))
        model.closeAll()
        model.releaseDrag(token: first)
        #expect(releases == 0)
        model.releaseDrag(token: second)
        #expect(releases == 1)
        model.releaseDrag(token: first)
        model.releaseDrag(token: second)
        #expect(releases == 1, "Receiver completion must be idempotent")
    }

    @Test func unknownCardCannotAcquireATransferAndUnknownCompletionCannotUnpauseADrag() throws {
        let model = QAOModel()
        model.autoCloseSeconds = 2
        #expect(model.beginDrag(id: UUID()) == nil)
        let dragged = try item()
        model.insert(dragged)
        let start = Date()
        let token = try #require(model.beginDrag(id: dragged.id, now: start))
        model.releaseDrag(token: UUID(), now: start.addingTimeInterval(10))
        model.closeExpired(now: start.addingTimeInterval(10))
        #expect(model.item(id: dragged.id) != nil)
        model.releaseDrag(token: token, now: start.addingTimeInterval(10))
        model.closeExpired(now: start.addingTimeInterval(13))
        #expect(model.items.isEmpty)
    }
}
