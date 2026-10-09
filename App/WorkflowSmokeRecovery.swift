#if DEBUG
    import Foundation
    import CoreGraphics
    import OCCore
    import OCExport
    import OCPlatform
    import OCRecording
    import OCSettings
    import OCUIRecording

    extension WorkflowSmoke {
        static func stagingFailureCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let blocker = resultDir.appendingPathComponent("no-staging-directory")
            try Data([1]).write(to: blocker)
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update {
                $0.afterCapture.autoSave = false
                $0.soundsEnabled = false
                $0.historyRetention = .off
                $0.qaoAutoCloseSeconds = nil
            }
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: SystemPermissionBackend()),
                files: JournaledFileStore(root: blocker))
            try await session.nameAndDeliver(
                output: CaptureCoordinator.Output(kind: .area, image: image, scale: .retina, window: nil),
                copyRequested: false)
            await settle()
            let item = session.newestCaptureItem
            let retained =
                item?.prepared.staged == nil && (try? item?.resolvedImage().width) == image.width
                && item?.prepared.encoded.byteCount ?? 0 > 0 && session.qaoController.isVisible
            session.qaoModel.closeAll()
            session.qaoController.hide()
            session.toast.hide()
            return CaseRecord(
                name: "WF-05 staging-failure-recovery", passed: retained,
                details: "Unwritable Temp retained encoded bytes and pixels in a usable card")
        }

        static func movieSaveFailureCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let source = resultDir.appendingPathComponent("finished-fixture.gif")
            try? FileManager.default.removeItem(at: source)
            let encoder = try GIFEncodeSession(url: source)
            try encoder.append(image, delay: 0.25)
            try encoder.append(image, delay: 0.25)
            try encoder.finish()
            let byteCount = try Data(contentsOf: source).count
            let info = MovieInfo(
                durationSeconds: 0.5, byteCount: byteCount, pixelWidth: image.width, pixelHeight: image.height)
            let finished = FinishedRecording(
                bundleURL: nil, flattenedStagedURL: source, info: info, flavor: .gif, duration: 0.5,
                droppedVideo: 0, droppedAudio: 0, droppedCamera: 0, idleVideo: 0, pauseCount: 0)
            let blocker = resultDir.appendingPathComponent("no-movie-save-directory")
            try Data([1]).write(to: blocker)
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let blockedFolder = blocker.path
            try await settings.update {
                $0.saveFolderPath = blockedFolder
                $0.afterCapture.recording.autoSave = true
                $0.soundsEnabled = false
                $0.historyRetention = .off
                $0.qaoAutoCloseSeconds = nil
            }
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: SystemPermissionBackend()),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("movie-staging")))
            let selection = RecordingSetupSelection(prefs: .init(), target: .display(index: 0, name: "Fixture"))
            await session.deliverRecording(finished, selection: selection)
            await settle()
            guard let item = session.newestCaptureItem else {
                throw OCError(code: .internalInvariant, details: ["case": "missing-recording-recovery-card"])
            }
            let retained =
                item.isMovie && !item.autoSaved && item.savedURL == nil
                && FileManager.default.fileExists(atPath: source.path)
            let folder = resultDir.appendingPathComponent("recovered-movies", isDirectory: true).path
            try await settings.update { $0.saveFolderPath = folder }
            let saved = try await session.saveItem(item)
            let decoded = try GIFDecoder.decode(url: saved)
            session.qaoModel.closeAll()
            session.qaoController.hide()
            session.toast.hide()
            return CaseRecord(
                name: "REC-15/WF-05 movie-save-recovery", passed: retained && abs(decoded.duration - 0.5) < 0.05,
                details: "Failed recording auto-save preserved a playable GIF and later Save recovered it")
        }
    }
#endif
