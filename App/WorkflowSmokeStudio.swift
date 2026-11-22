#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCRecording
    import OCStudio
    import OCUIStudio

    extension WorkflowSmoke {
        static func studioCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let movie = resultDir.appendingPathComponent("synthetic.mp4")
            try? FileManager.default.removeItem(at: movie)
            try await makeMovie(image: image, url: movie)
            let package = resultDir.appendingPathComponent("studio-\(UUID().uuidString).ocproj", isDirectory: true)
            let loaded = try await StudioStore.createFromImport(movieURL: movie, packageURL: package)
            let model = StudioDocumentModel(
                document: loaded.document, journal: try loaded.loadJournal(),
                capabilities: StudioCapabilities.resolve(
                    files: loaded.document.source.files, kind: .flatImport, mixedAudio: false),
                packageURL: package)
            model.onSave = { document in
                _ = try StudioStore.save(document: document, packageURL: package, appVersion: "ui-smoke")
            }
            model.configurePreview(
                screenURL: loaded.sourceURL(name: loaded.document.source.files.screen), cameraURL: nil)
            let controller = StudioWindowController(
                model: model, title: movie.deletingPathExtension().lastPathComponent)
            controller.show()
            let previewReady = await wait { model.previewImage != nil }
            model.playhead = model.timelineDuration / 2
            model.splitAtPlayhead()
            await settle()
            let edited = model.segments.count == 2 && controller.window.isDocumentEdited
            controller.window.undoManager?.undo()
            let undone = model.segments.count == 1
            controller.window.undoManager?.redo()
            let redone = model.segments.count == 2
            model.save()
            await settle()
            let reopened = try StudioStore.open(packageURL: package)
            let saved = reopened.document.segments.count == 2 && !model.isDirty && !controller.window.isDocumentEdited
            controller.window.performClose(nil)
            let closed = !controller.isVisible
            let revision = try StudioExportRevision.capture(document: reopened.document, packageURL: package)
            let output = resultDir.appendingPathComponent("studio-export.mp4")
            try? FileManager.default.removeItem(at: output)
            try await StudioRenderer.export(revision: revision, preset: .sourceSize, outputURL: output)
            let info = try await MovieProbe.probe(url: output)
            return CaseRecord(
                name: "VED-01/02/08 native-studio-round-trip",
                passed: previewReady && edited && undone && redone && saved && closed && info.durationSeconds > 0,
                details:
                    "Synthetic MP4 imported, previewed, split/undone/redone, saved/reopened and exported as playable media "
                    + "(preview=\(previewReady) edited=\(edited) undone=\(undone) redone=\(redone) saved=\(saved) "
                    + "closed=\(closed) dur=\(info.durationSeconds))")
        }

        static func makeMovie(image: CGImage, url: URL) async throws {
            let writer = MP4FileWriter()
            try writer.start(url: url, width: image.width, height: image.height, frameRate: .fps30, codec: .h264)
            for index in 0..<30 {
                guard let buffer = PixelBufferConvert.toPixelBuffer(image) else {
                    writer.cancel()
                    throw OCError(code: .recordingFailed)
                }
                var appended = false
                for _ in 0..<200 {
                    if writer.append(buffer, at: .init(value: Int64(index), timescale: 30)) {
                        appended = true
                        break
                    }
                    try await Task.sleep(for: .milliseconds(5))
                }
                guard appended else {
                    writer.cancel()
                    throw OCError(code: .recordingFailed)
                }
            }
            _ = try await writer.finish()
        }
    }
#endif
