import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCUIOverlay
import TestSupport
import Testing

@MainActor
private func qaoItem(filename: String = "Shot.png") throws -> QAOItem {
    let image = try #require(SyntheticCaptureImage.quadrantCard())
    let thumbnail = NSImage(cgImage: image, size: NSSize(width: 96, height: 64))
    let encoded = EncodedImage(data: Data(repeating: 0, count: 128), format: .png, pixelWidth: 64, pixelHeight: 64)
    return QAOItem(
        kind: .area, thumbnail: thumbnail, fullImage: image,
        pixelSize: CGSize(width: 64, height: 64), byteCount: 128,
        filename: filename,
        prepared: PreparedImage(encoded: encoded, filename: filename),
        scale: .retina)
}

@Suite struct QAOModelTests {
    @Test @MainActor func imageReplacementDoesNotReuseTheOldExport() throws {
        let model = QAOModel()
        var item = try qaoItem()
        item.savedURL = URL(fileURLWithPath: "/tmp/previous-export.png")
        item.autoSaved = true
        model.insert(item)
        let replacement = try #require(SyntheticCaptureImage.quadrantCard(width: 32, height: 64))
        let encoded = try ImageEncoder.encode(replacement, format: .png, quality: 1)
        model.replaceImage(
            id: item.id, fullImage: replacement, thumbnail: item.thumbnail,
            prepared: PreparedImage(encoded: encoded, filename: item.filename), scale: .retina)
        let changed = try #require(model.item(id: item.id))
        #expect(changed.savedURL == nil, "QAO-05/IO-02: drag/save must use the displayed revision")
        #expect(!changed.autoSaved)
        #expect(changed.pixelSize == CGSize(width: 32, height: 64))
        #expect(item.savedURL != nil)
    }

    @Test @MainActor func insertStacksNewestFirst() throws {
        let model = QAOModel()
        model.insert(try qaoItem(filename: "a.png"))
        model.insert(try qaoItem(filename: "b.png"))
        #expect(model.items.map { $0.filename } == ["b.png", "a.png"])
        #expect(model.focusedItemID == model.items.first?.id)
    }

    @Test @MainActor func visibleWindowIsThreeWithOverflow() throws {
        let model = QAOModel()
        for index in 0..<5 { model.insert(try qaoItem(filename: "\(index).png")) }
        #expect(model.visibleItems.count == 3)
        #expect(model.overflowItems.count == 2)
    }

    @Test @MainActor func closeRetainsLastClosedForRestore() throws {
        let model = QAOModel()
        model.insert(try qaoItem(filename: "a.png"))
        model.insert(try qaoItem(filename: "b.png"))
        model.close(id: model.items.first?.id ?? UUID())
        #expect(model.items.count == 1)
        model.restoreLastClosed()
        #expect(model.items.count == 2)
        #expect(model.items.first?.filename == "b.png")
    }

    @Test @MainActor func retentionBoundReleasesOldest() throws {
        let model = QAOModel()
        var released: [UUID] = []
        model.onRelease = { released.append($0.id) }
        for index in 0..<(QAOModel.maxRetained + 2) { model.insert(try qaoItem(filename: "\(index).png")) }
        #expect(model.items.count == QAOModel.maxRetained)
        #expect(released.count == 2)
    }

    @Test @MainActor func autoCloseSkipsHoveredAndKeyPanel() throws {
        let model = QAOModel()
        model.autoCloseSeconds = -1
        let item = try qaoItem()
        model.insert(item)
        model.hovering.insert(item.id)
        model.closeExpired(now: Date())
        #expect(model.items.count == 1)
        model.hovering.remove(item.id)
        model.panelKey = true
        model.closeExpired(now: Date())
        #expect(model.items.count == 1)
        model.panelKey = false
        model.closeExpired(now: Date())
        #expect(model.items.isEmpty)
    }

    @Test @MainActor func hoverPausePreservesRemainingAutoCloseTime() throws {
        let model = QAOModel()
        model.autoCloseSeconds = 3
        let item = try qaoItem()
        model.insert(item)
        let start = Date()
        model.hovering.insert(item.id)
        model.closeExpired(now: start.addingTimeInterval(10))
        model.hovering.remove(item.id)
        model.closeExpired(now: start.addingTimeInterval(11))
        #expect(model.items.count == 1, "QAO-08: leaving a long hover must not instantly discard the card")
        model.closeExpired(now: start.addingTimeInterval(14))
        #expect(model.items.isEmpty)
    }

    @Test @MainActor func cycleFocusReachesOverflow() throws {
        let model = QAOModel()
        for index in 0..<5 { model.insert(try qaoItem(filename: "\(index).png")) }
        var seen: Set<UUID> = []
        for _ in 0..<5 {
            model.cycleFocus(forward: true)
            if let focused = model.focusedItemID { seen.insert(focused) }
        }
        #expect(seen.count == 5)
        #expect(model.expandedOverflow, "QAO-04: keyboard focus must reveal overflow cards")
    }

    @Test func sizeFormattingUsesMeasuredBytes() {
        #expect(QAOModelFormat.size(512, bytesFormat: "%@ bytes") == "512 bytes")
        #expect(QAOModelFormat.size(2048, kbFormat: "%@ KB") == "2.0 KB")
        #expect(QAOModelFormat.size(3 * 1024 * 1024, mbFormat: "%@ MB") == "3.0 MB")
    }

    @Test func durationFormatsMinutesAndHours() {
        #expect(QAOModelFormat.duration(0) == "0:00")
        #expect(QAOModelFormat.duration(12.5) == "0:12")
        #expect(QAOModelFormat.duration(3723) == "1:02:03")
    }

    @Test @MainActor func movieCardsReportThemselves() throws {
        var item = try qaoItem(filename: "Clip.mp4")
        #expect(item.isMovie == false)
        item.kind = .record
        item.movie = QAOMovie(durationSeconds: 12.5, audioSummary: "mic+system")
        #expect(item.isMovie == true)
        let model = QAOModel()
        model.insert(item)
        #expect(model.visibleItems.first?.isMovie == true)
    }
}

@Suite struct QAOMemoryTests {
    @MainActor
    private func imageItem(name: String) throws -> QAOItem {
        let image = try #require(SyntheticCaptureImage.quadrantCard(width: 128, height: 64))
        let poster = try #require(SyntheticCaptureImage.quadrantCard(width: 8, height: 8))
        let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
        return QAOItem(
            kind: .area, thumbnail: NSImage(cgImage: poster, size: NSSize(width: 8, height: 8)),
            fullImage: image, pixelSize: CGSize(width: 1, height: 1), byteCount: encoded.byteCount,
            filename: name, prepared: PreparedImage(encoded: encoded, filename: name), scale: .retina)
    }

    @Test @MainActor func decodedRasterEvictionKeepsAllUnsavedCapturesUsable() throws {
        let model = QAOModel(retainedByteLimit: 100_000)
        model.autoCloseSeconds = nil
        for index in 0..<6 {
            model.insert(try imageItem(name: "large-\(index).png"))
        }
        #expect(model.items.count == 6, "QAO-07: memory pressure must not discard unsaved cards")
        #expect(model.retainedByteCost <= 100_000)
        #expect(model.items.last?.fullImage == nil)
        for item in model.items {
            let pixels = try item.resolvedImage()
            #expect(pixels.width == 128 && pixels.height == 64, "Use the exact flattened capture, not its thumbnail")
        }
    }

    @Test @MainActor func restoreLastClosedSurvivesDecodedCachePressure() throws {
        let model = QAOModel(retainedByteLimit: 50_000)
        let first = try imageItem(name: "first.png")
        model.insert(first)
        model.close(id: first.id)
        model.insert(try imageItem(name: "new.png"))
        #expect(model.lastClosed?.id == first.id)
        #expect(model.lastClosed?.fullImage == nil)
        model.restoreLastClosed()
        let restored = try #require(model.item(id: first.id))
        #expect(try restored.resolvedImage().width == 128)
        #expect(model.items.count == 2)
    }

    @Test @MainActor func smallCapturesStillRetainTheFullStack() throws {
        let model = QAOModel()
        model.autoCloseSeconds = nil
        for index in 0..<QAOModel.maxRetained {
            var item = try qaoItem(filename: "small-\(index).png")
            item.pixelSize = CGSize(width: 64, height: 64)
            model.insert(item)
        }
        #expect(model.items.count == QAOModel.maxRetained)
    }
}
