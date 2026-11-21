import AppKit
import Foundation
import OCCore
import OCPlatform
import Testing
import UniformTypeIdentifiers

@Suite @MainActor struct FileDragTransferTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ provider: NSFilePromiseProvider, to destination: URL) async throws {
        let delegate = try #require(provider.delegate)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.filePromiseProvider(provider, writePromiseTo: destination) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    @Test func providerOwnsItsWeakDelegateAfterThePointerDragEnds() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        let bytes = Data((0..<4096).map { UInt8($0 % 256) })
        try bytes.write(to: source)
        var ended = 0
        var released = 0
        var transfer: FileDragTransfer? = FileDragTransfer(
            content: try FileDragContent(source: .file(source), filename: "Capture.mp4", type: .mpeg4Movie),
            onDragEnded: { ended += 1 }, onRelease: { released += 1 })
        weak let retainedDelegate = transfer
        var provider: NSFilePromiseProvider? = autoreleasepool { transfer?.makePasteboardWriter() }
        transfer?.finishDragging()
        transfer?.finishDragging()
        transfer = nil
        #expect(ended == 1 && released == 0)
        #expect(retainedDelegate != nil)
        let destination = root.appendingPathComponent("delayed.mp4")
        try await write(try #require(provider), to: destination)
        #expect(try Data(contentsOf: destination) == bytes, "REC-15: delayed receivers copy movie bytes, not posters")
        #expect(try Data(contentsOf: source) == bytes, "Drag never moves or modifies the source")
        provider = nil
        for _ in 0..<100 where released == 0 { await Task.yield() }
        #expect(retainedDelegate == nil)
        #expect(ended == 1 && released == 1)
    }

    @Test func byteRepresentationAndPromisedFileUseTheSameCapturedBytes() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data((0..<128).map { UInt8($0) })
        let transfer = FileDragTransfer(
            content: try FileDragContent(source: .bytes(bytes), filename: "Capture.heic", type: .heic))
        let provider = transfer.makePasteboardWriter()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(provider.fileType == UTType.heic.identifier)
        #expect(provider.writableTypes(for: pasteboard).contains(NSPasteboard.PasteboardType(UTType.heic.identifier)))
        #expect(!provider.writableTypes(for: pasteboard).contains(.png))
        #expect(
            provider.pasteboardPropertyList(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)) as? Data
                == bytes)
        let destination = root.appendingPathComponent("receiver.heic")
        transfer.finishDragging()
        try await write(provider, to: destination)
        #expect(try Data(contentsOf: destination) == bytes)
        #expect(transfer.operationQueue(for: provider) !== OperationQueue.main)
        #expect(transfer.operationQueue(for: provider).maxConcurrentOperationCount == 1)
    }

    @Test func movieRepresentationOffersAFileURLWithoutThePosterType() throws {
        let source = URL(fileURLWithPath: "/tmp/owned-movie.mp4")
        let transfer = FileDragTransfer(
            content: try FileDragContent(source: .file(source), filename: "Capture.mp4", type: .mpeg4Movie))
        let provider = transfer.makePasteboardWriter()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(provider.writableTypes(for: pasteboard).contains(.fileURL))
        #expect(!provider.writableTypes(for: pasteboard).contains(.png))
        #expect(provider.pasteboardPropertyList(forType: .fileURL) as? String == source.absoluteString)
        #expect(provider.delegate?.filePromiseProvider(provider, fileNameForType: provider.fileType) == "Capture.mp4")
    }

    @Test func failedPromisesKeepExistingReceiverFilesAndReportTypedErrors() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("previous.png")
        let previous = Data("previous-user-file".utf8)
        try previous.write(to: destination)
        let transfer = FileDragTransfer(
            content: try FileDragContent(source: .bytes(Data("new".utf8)), filename: "Capture.png", type: .png))
        do {
            try await write(transfer.makePasteboardWriter(), to: destination)
            Issue.record("IO-02: promised output must not overwrite an existing receiver file")
        } catch let error as OCError {
            #expect(error.code == .fileCommitFailed)
        }
        #expect(try Data(contentsOf: destination) == previous)
        let missing = FileDragTransfer(
            content: try FileDragContent(
                source: .file(root.appendingPathComponent("missing.mp4")),
                filename: "Capture.mp4", type: .mpeg4Movie))
        do {
            try await write(missing.makePasteboardWriter(), to: root.appendingPathComponent("missing-output.mp4"))
            Issue.record("A missing movie source must fail, not publish a poster")
        } catch let error as OCError {
            #expect(error.code == .fileCommitFailed)
        }
    }

    @Test func abandonedTransferEndsAndReleasesOnce() {
        var ended = 0
        var released = 0
        autoreleasepool {
            _ = try? FileDragTransfer(
                content: FileDragContent(source: .bytes(Data()), filename: "Capture.png", type: .png),
                onDragEnded: { ended += 1 }, onRelease: { released += 1 })
        }
        #expect(ended == 1 && released == 1, "QAO-08: interrupted preparation cannot leave a permanent timer pause")
    }

    @Test func invalidSuggestedFilenameAndNonlocalSourceAreRefused() throws {
        for filename in ["", ".", "..", "../Capture.png", "sub\\Capture.png"] {
            #expect(throws: OCError.self) {
                try FileDragContent(source: .bytes(Data()), filename: filename, type: .png)
            }
        }
        let nonlocal = try #require(URL(string: "https://invalid.example/Capture.mp4"))
        #expect(throws: OCError.self) {
            try FileDragContent(source: .file(nonlocal), filename: "Capture.mp4", type: .mpeg4Movie)
        }
        let hosted = try #require(URL(string: "file://remote.example/Capture.mp4"))
        #expect(throws: OCError.self) {
            try FileDragContent(source: .file(hosted), filename: "Capture.mp4", type: .mpeg4Movie)
        }
    }

    @Test func failedDragPrepareClearsPressPointWithoutRepeating() throws {
        let view = FileDragSourceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.previewImage = NSImage(size: NSSize(width: 10, height: 10))
        var prepareCount = 0
        view.onPrepare = {
            prepareCount += 1
            return nil
        }
        let down = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        let drag1 = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDragged, location: NSPoint(x: 20, y: 20), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        let drag2 = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDragged, location: NSPoint(x: 30, y: 30), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: down)
        view.mouseDragged(with: drag1)
        view.mouseDragged(with: drag2)
        #expect(prepareCount == 1)
    }
}
