#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCRecording
    import OCSettings
    import OCUIOverlay
    import OCUIRecording

    /// Only the receiver callback and watchdog touch this continuation;
    /// every access is locked and only one completion can resume it.
    private nonisolated final class WorkflowPromiseResult: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(url: URL, offMain: Bool), Error>?

        init(_ continuation: CheckedContinuation<(url: URL, offMain: Bool), Error>) {
            self.continuation = continuation
        }

        func finish(_ result: Result<(url: URL, offMain: Bool), Error>) {
            let pending = lock.withLock {
                let value = continuation
                continuation = nil
                return value
            }
            pending?.resume(with: result)
        }
    }

    /// The provider is an identity argument only on this worker: all of its
    /// configuration stays on MainActor. Our concrete delegate reads only
    /// immutable Sendable content; completion state is protected above.
    private nonisolated final class WorkflowPromiseWrite: @unchecked Sendable {
        private let provider: NSFilePromiseProvider
        private let delegate: FileDragTransfer
        private let destination: URL
        private let result: WorkflowPromiseResult

        @MainActor init(
            provider: NSFilePromiseProvider, delegate: FileDragTransfer, destination: URL, result: WorkflowPromiseResult
        ) {
            self.provider = provider
            self.delegate = delegate
            self.destination = destination
            self.result = result
        }

        func perform() {
            delegate.filePromiseProvider(provider, writePromiseTo: destination) { [result, destination] error in
                if let error {
                    result.finish(.failure(error))
                } else {
                    result.finish(.success((destination, !Thread.isMainThread)))
                }
            }
        }
    }

    @MainActor
    private final class WorkflowDragTransfer {
        let session: SessionController
        let item: QAOItem
        var transfer: FileDragTransfer?
        var provider: NSFilePromiseProvider?

        init(session: SessionController, item: QAOItem, source: FileDragSourceView) throws {
            self.session = session
            self.item = item
            guard let transfer = source.onPrepare?() else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-preparation"])
            }
            self.transfer = transfer
            provider = autoreleasepool { transfer.makePasteboardWriter() }
        }

        func finishPointerDrag() {
            transfer?.finishDragging()
            transfer = nil
        }
    }

    extension WorkflowSmoke {
        static func imageDragLifetimeCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let session = try await dragFixtureSession(root: resultDir.appendingPathComponent("image-drag"))
            defer {
                session.qaoModel.closeAll()
                session.qaoController.hide()
                session.qaoController.closePreview()
            }
            try await session.nameAndDeliver(
                output: CaptureCoordinator.Output(kind: .area, image: image, scale: .retina, window: nil),
                copyRequested: false)
            await settle()
            let fixture = try dragFixture(session: session)
            let preview = try await thumbnailPreviewWorks(session: session, item: fixture.item)
            session.qaoModel.autoCloseSeconds = 0.1
            session.qaoModel.hovering = []
            session.qaoModel.panelKey = false
            await settle()
            session.qaoModel.closeExpired(now: Date())
            let paused = session.qaoModel.item(id: fixture.item.id) != nil
            try await session.applyTransform(.rotateRight, item: fixture.item)
            let result = try await closeAndReceiveImage(fixture, image: image, root: resultDir)
            return CaseRecord(
                name: "QAO-03/08 native-image-drag-lifetime", passed: paused && preview && result,
                details:
                    "Native thumbnail callback paused expiry; double-click preview and delayed exact-revision delivery passed: "
                    + "\(paused)/\(preview)/\(result)")
        }

        private static func closeAndReceiveImage(_ fixture: WorkflowDragTransfer, image: CGImage, root: URL)
            async throws
            -> Bool
        {
            guard let staged = fixture.item.prepared.staged?.fileURL else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-image-staging"])
            }
            insertNewerCard(session: fixture.session, image: image, encoded: fixture.item.prepared.encoded)
            fixture.session.qaoModel.closeAll()
            fixture.finishPointerDrag()
            let held = FileManager.default.fileExists(atPath: staged.path)
            let delivery = try await receivePromise(fixture, directory: root.appendingPathComponent("image-drop"))
            let bytes = try Data(contentsOf: delivery.url)
            let decoded = SessionController.decodeImage(bytes)
            let exact =
                bytes == fixture.item.prepared.encoded.data
                && decoded?.width == Int(fixture.item.pixelSize.width)
                && decoded?.height == Int(fixture.item.pixelSize.height)
                && delivery.url.lastPathComponent == fixture.item.filename
            fixture.provider = nil
            let released = await wait { !FileManager.default.fileExists(atPath: staged.path) }
            return held && exact && delivery.offMain && released
        }

        static func movieDragLifetimeCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let dragDir = resultDir.appendingPathComponent("movie-drag")
            let dropDir = resultDir.appendingPathComponent("movie-drop")
            try? FileManager.default.removeItem(at: dragDir)
            try? FileManager.default.removeItem(at: dropDir)
            let session = try await dragFixtureSession(root: dragDir)
            defer {
                session.qaoModel.closeAll()
                session.qaoController.hide()
            }
            let finished = try finishedDragMovie(image: image, root: resultDir)
            await session.deliverRecording(
                finished,
                selection: RecordingSetupSelection(prefs: .init(), target: .display(index: 0, name: "Fixture")))
            await settle()
            guard let item = session.newestCaptureItem else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-movie-card"])
            }
            _ = try await session.saveItem(item)
            await settle()
            let fixture = try dragFixture(session: session)
            guard case .file(let snapshot)? = fixture.transfer?.content.source else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-movie-snapshot"])
            }
            let bytes = try Data(contentsOf: snapshot)
            await session.applyRename(item: fixture.item, name: "Renamed-drag-movie.gif")
            guard let renamed = session.qaoModel.item(id: fixture.item.id)?.savedURL else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-movie-rename"])
            }
            insertNewerCard(session: session, image: image, encoded: fixture.item.prepared.encoded)
            session.qaoModel.closeAll()
            fixture.finishPointerDrag()
            let held = FileManager.default.fileExists(atPath: snapshot.path)
            let delivery = try await receivePromise(fixture, directory: resultDir.appendingPathComponent("movie-drop"))
            let decoded = try GIFDecoder.decode(url: delivery.url)
            let exact = try Data(contentsOf: delivery.url) == bytes && abs(decoded.duration - 0.5) < 0.05
            fixture.provider = nil
            let released = await wait { !FileManager.default.fileExists(atPath: snapshot.path) }
            let savedIntact = try Data(contentsOf: renamed) == bytes
            return CaseRecord(
                name: "REC-15 native-movie-drag-lifetime",
                passed: held && exact && delivery.offMain && released && savedIntact,
                details:
                    "Managed snapshot survived rename/close and delivered a playable GIF; cleanup followed receiver release: "
                    + "\(held)/\(exact)/\(released); user export intact: \(savedIntact)")
        }

        private static func dragFixtureSession(root: URL) async throws -> SessionController {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let folder = root.appendingPathComponent("exports").path
            try await settings.update {
                $0.afterCapture.autoSave = false
                $0.afterCapture.recording.autoSave = false
                $0.saveFolderPath = folder
                $0.soundsEnabled = false
                $0.historyRetention = .off
                $0.qaoAutoCloseSeconds = nil
            }
            return SessionController(
                settings: settings, permissions: PermissionService(backend: WorkflowPermissionBackend()),
                files: JournaledFileStore(root: root.appendingPathComponent("files")))
        }

        private static func dragFixture(session: SessionController) throws -> WorkflowDragTransfer {
            guard let item = session.newestCaptureItem,
                let source = dragSource(in: session.qaoController.anchorView, id: item.id)
            else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-native-thumbnail"])
            }
            return try WorkflowDragTransfer(session: session, item: item, source: source)
        }

        private static func dragSource(in view: NSView?, id: UUID) -> FileDragSourceView? {
            guard let view else { return nil }
            if let source = view as? FileDragSourceView,
                source.identifier?.rawValue == "qao-drag-\(id.uuidString)"
            {
                return source
            }
            return view.subviews.lazy.compactMap { dragSource(in: $0, id: id) }.first
        }

        private static func thumbnailPreviewWorks(session: SessionController, item: QAOItem) async throws -> Bool {
            guard let source = dragSource(in: session.qaoController.anchorView, id: item.id),
                let window = source.window,
                let event = NSEvent.mouseEvent(
                    with: .leftMouseDown,
                    location: source.convert(NSPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 2, pressure: 1)
            else { throw OCError(code: .internalInvariant, details: ["case": "drag-preview-event"]) }
            source.mouseDown(with: event)
            await settle()
            let shown = NSApplication.shared.windows.contains {
                $0.isVisible && $0.title == item.filename && $0.styleMask.contains(.titled)
            }
            session.qaoController.closePreview()
            return shown
        }

        private static func insertNewerCard(session: SessionController, image: CGImage, encoded: EncodedImage) {
            session.qaoModel.insert(
                QAOItem(
                    kind: .area, thumbnail: NSImage(cgImage: image, size: NSSize(width: 96, height: 54)),
                    fullImage: image, pixelSize: CGSize(width: image.width, height: image.height),
                    byteCount: encoded.byteCount,
                    filename: "Newer-drag-fixture.png",
                    prepared: PreparedImage(encoded: encoded, filename: "Newer-drag-fixture.png"),
                    scale: .retina))
        }

        private static func finishedDragMovie(image: CGImage, root: URL) throws -> FinishedRecording {
            let source = root.appendingPathComponent("finished-drag-fixture.gif")
            let encoder = try GIFEncodeSession(url: source)
            try encoder.append(image, delay: 0.25)
            try encoder.append(image, delay: 0.25)
            try encoder.finish()
            return FinishedRecording(
                bundleURL: nil, flattenedStagedURL: source,
                info: MovieInfo(
                    durationSeconds: 0.5, byteCount: try Data(contentsOf: source).count,
                    pixelWidth: image.width, pixelHeight: image.height),
                flavor: .gif, duration: 0.5, droppedVideo: 0, droppedAudio: 0, droppedCamera: 0, idleVideo: 0,
                pauseCount: 0)
        }

        private static func receivePromise(_ fixture: WorkflowDragTransfer, directory: URL) async throws -> (
            url: URL, offMain: Bool
        ) {
            guard let provider = fixture.provider, let delegate = provider.delegate as? FileDragTransfer else {
                throw OCError(code: .internalInvariant, details: ["case": "drag-promise-provider"])
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let filename = delegate.filePromiseProvider(provider, fileNameForType: provider.fileType)
            let destination = directory.appendingPathComponent(filename)
            let queue = delegate.operationQueue(for: provider)
            return try await withCheckedThrowingContinuation { continuation in
                let result = WorkflowPromiseResult(continuation)
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    result.finish(
                        .failure(OCError(code: .internalInvariant, details: ["case": "drag-promise-timeout"])))
                }
                let invocation = WorkflowPromiseWrite(
                    provider: provider, delegate: delegate, destination: destination, result: result)
                queue.addOperation { invocation.perform() }
            }
        }
    }
#endif
