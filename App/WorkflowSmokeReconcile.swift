#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCAnnotation
    import OCCore
    import OCExport
    import OCHistory
    import OCPlatform
    import OCRecording
    import OCSettings
    import OCStudio
    import OCUIEditor

    @objc private protocol WorkflowReconcileActions {
        func saveProjectDocument(_ sender: Any?)
    }

    @MainActor
    private final class WorkflowSaveCounter {
        var count = 0
    }

    extension WorkflowSmoke {
        static func lifecycleCases(
            records: [CaseRecord], image: CGImage, resultDir: URL
        ) async throws -> [CaseRecord] {
            var completed = records
            try checkpoint("studio-documents", records: completed, dir: resultDir)
            completed.append(try await studioDocumentsCase(image: image, resultDir: resultDir))
            try checkpoint("history-project-reopen", records: completed, dir: resultDir)
            completed.append(try await sessionHistoryProjectCase(image: image, resultDir: resultDir))
            try checkpoint("synthetic-crash-reconcile", records: completed, dir: resultDir)
            completed.append(try await syntheticCrashReconcileCase(resultDir: resultDir))
            return completed
        }

        // MARK: - StudioDocuments

        private static func studioDocumentsCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let dir = resultDir.appendingPathComponent("studio-docs", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let savedMovie = dir.appendingPathComponent("clip.mp4")
            let unsavedMovie = dir.appendingPathComponent("unsaved.mp4")
            try await makeMovie(image: image, url: savedMovie)
            try await makeMovie(image: image, url: unsavedMovie)

            let files = JournaledFileStore(root: dir.appendingPathComponent("files"))
            let history = HistoryStore(root: dir.appendingPathComponent("history"), files: files)
            let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
            let studioSaves = WorkflowSaveCounter()
            let studioDocs = makeRecordedStudioController(workspace: workspace, history: history) {
                studioSaves.count += 1
            }
            let tmpBefore = tempDirectoryNames()

            await studioDocs.openMovie(savedMovie, filename: "clip.mp4")
            let winReady = await wait {
                NSApplication.shared.windows.contains { $0.isVisible && $0.title == "clip" }
            }
            if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title == "clip" }) {
                _ = NSApplication.shared.sendAction(
                    #selector(WorkflowReconcileActions.saveProjectDocument(_:)), to: window, from: nil)
                _ = await wait { studioSaves.count >= 1 }
                _ = NSApplication.shared.sendAction(
                    #selector(WorkflowReconcileActions.saveProjectDocument(_:)), to: window, from: nil)
                _ = await wait { studioSaves.count >= 2 }
                window.performClose(nil)
            }
            let deduped = await history.entries(kind: .studio).count == 1
            let savedPkgExists = FileManager.default.fileExists(
                atPath: workspace.appendingPathComponent("clip.ocproj").path)
            let unsavedCleaned = await exerciseUnsavedStudioCleanup(
                studioDocs: studioDocs, movie: unsavedMovie, workspace: workspace)
            let leakedClips = tempDirectoryNames().subtracting(tmpBefore).filter {
                $0.hasPrefix("studio-clip-") && $0.hasSuffix(".m4a")
            }
            let passed = winReady && deduped && savedPkgExists && unsavedCleaned && leakedClips.isEmpty
            return CaseRecord(
                name: "VED-08/HIST-05 studio-documents-lifecycle", passed: passed,
                details: "savedKept=\(savedPkgExists) historyDeduped=\(deduped) unsavedCleaned=\(unsavedCleaned)")
        }

        private static func exerciseUnsavedStudioCleanup(
            studioDocs: StudioDocumentController, movie: URL, workspace: URL
        ) async -> Bool {
            await studioDocs.openMovie(movie, filename: "unsaved.mp4")
            let created = await wait {
                FileManager.default.fileExists(atPath: workspace.appendingPathComponent("unsaved.ocproj").path)
            }
            if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title == "unsaved" }) {
                window.performClose(nil)
            }
            let cleaned = await wait {
                !FileManager.default.fileExists(atPath: workspace.appendingPathComponent("unsaved.ocproj").path)
            }
            return created && cleaned
        }

        private static func makeRecordedStudioController(
            workspace: URL, history: HistoryStore, onRecorded: @escaping @MainActor () -> Void
        ) -> StudioDocumentController {
            let controller = StudioDocumentController(workspace: workspace, appVersion: "ui-smoke")
            controller.onRecordProject = { packageURL in
                Task { @MainActor in
                    let prior = await history.entries(kind: .studio).filter { $0.dedupeKey == packageURL.path }
                    let draft = HistoryDraft(
                        kind: .studio, displayName: packageURL.deletingPathExtension().lastPathComponent,
                        filename: packageURL.lastPathComponent,
                        asset: .project(sourceURL: packageURL, thumbnailData: nil),
                        dedupeKey: packageURL.path)
                    if let recorded = try? await history.record(draft) {
                        for old in prior where old.id != recorded.id {
                            await history.delete(id: old.id)
                        }
                    }
                    onRecorded()
                }
            }
            return controller
        }

        private static func tempDirectoryNames() -> Set<String> {
            Set(
                (try? FileManager.default.contentsOfDirectory(
                    atPath: FileManager.default.temporaryDirectory.path)) ?? [])
        }

        // MARK: - SessionHistory .ocproj Reopen

        private static func sessionHistoryProjectCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let dir = resultDir.appendingPathComponent("history-proj", isDirectory: true)
            let originalPkg = try saveSampleAnnotationProject(image: image, in: dir)
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let files = JournaledFileStore(root: dir.appendingPathComponent("files"))
            let history = HistoryStore(root: dir.appendingPathComponent("history"), files: files)
            let entry = try await history.record(
                HistoryDraft(
                    kind: .project, displayName: "annotated-sample", filename: "annotated-sample.ocproj",
                    asset: .project(sourceURL: originalPkg, thumbnailData: nil),
                    exportedPath: originalPkg.path, dedupeKey: originalPkg.path))

            let editor = EditorDocumentController(
                settings: settings, pipeline: ExportPipeline(files: files),
                recoveryDirectory: dir.appendingPathComponent("recovery"), appVersion: "ui-smoke")
            var openErrors: [OCError] = []
            var duplicateImports = 0
            editor.onOpenError = { openErrors.append($0) }
            editor.onImport = { _ in duplicateImports += 1 }

            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: WorkflowPermissionBackend()),
                files: files)
            session.historyStore = history
            session.onOpenHistoryProject = { url in
                Task { @MainActor in await editor.open(urls: [url]) }
            }
            await session.historyAnnotate(entry: entry)
            let opened = await wait { editor.openDocumentCount == 1 }
            for window in NSApplication.shared.windows where window.isVisible && window.title == "annotated-sample" {
                window.performClose(nil)
            }
            let closed = await wait { editor.openDocumentCount == 0 }
            let stagedDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("history-open-\(entry.id.uuidString)/annotated-sample.ocproj")
            let workingCleaned = !FileManager.default.fileExists(atPath: stagedDir.path)
            let passed = opened && openErrors.isEmpty && duplicateImports == 0 && closed && workingCleaned
            return CaseRecord(
                name: "HIST-02/05 session-history-project-reopen", passed: passed,
                details:
                    "opened=\(opened) errors=\(openErrors.count) dupImports=\(duplicateImports) cleaned=\(workingCleaned)"
            )
        }

        private static func saveSampleAnnotationProject(image: CGImage, in dir: URL) throws -> URL {
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let originalPkg = dir.appendingPathComponent("annotated-sample.ocproj", isDirectory: true)
            var doc = AnnotationDocument(baseImage: image)
            doc.objects = [
                .shape(
                    id: UUID(),
                    object: ShapeObject(
                        kind: .rectangle, rect: CodableRect(CGRect(x: 10, y: 10, width: 40, height: 30))))
            ]
            _ = try ProjectStore.save(
                LoadedProject(
                    document: doc, envelope: ProjectEnvelope(kind: .annotation, appVersion: "ui-smoke"),
                    compatibility: .compatible),
                to: originalPkg, appVersion: "ui-smoke")
            return originalPkg
        }

        // MARK: - Synthetic Crash Reconciliation

        private static func syntheticCrashReconcileCase(resultDir: URL) async throws -> CaseRecord {
            let root = resultDir.appendingPathComponent("synthetic-reconcile", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            let stagingRoot = root.appendingPathComponent("staging", isDirectory: true)
            let retainedRoot = root.appendingPathComponent("retained", isDirectory: true)
            try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

            let completeTake = stagingRoot.appendingPathComponent("take-complete.staging", isDirectory: true)
            try await writeSyntheticRecordingStage(at: completeTake, includeManifest: true)
            let missingManifest = stagingRoot.appendingPathComponent("take-nomf.staging", isDirectory: true)
            try await writeSyntheticRecordingStage(at: missingManifest, includeManifest: false)
            let staleFlattened = stagingRoot.appendingPathComponent("aborted.flattened.mp4")
            try Data("partial".utf8).write(to: staleFlattened)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: staleFlattened.path)

            let dispositions = await RecordingReconciler.reconcile(stagingRoot: stagingRoot)
            let hasRecovered = dispositions.contains {
                if case .recovered("take-complete.staging") = $0 { true } else { false }
            }
            let hasQuarantined = dispositions.contains {
                if case .quarantined("take-nomf.staging", "no-manifest") = $0 { true } else { false }
            }
            let hasDiscarded = dispositions.contains {
                if case .discarded("aborted.flattened.mp4", "stale-flattened") = $0 { true } else { false }
            }
            let recoveredList = RecordingReconciler.recoveredBundles(stagingRoot: stagingRoot)
            var studioLoadOK = false
            if let recoveredURL = recoveredList.first {
                let committed = try await RecordingReconciler.commitRecoveredBundle(
                    at: recoveredURL, retainedRoot: retainedRoot)
                let pkg = root.appendingPathComponent("reconciled.ocproj", isDirectory: true)
                let loaded = try await StudioStore.createFromBundle(bundleURL: committed, packageURL: pkg)
                studioLoadOK = loaded.document.source.width == 64 && loaded.document.source.height == 64
            }
            let passed = hasRecovered && hasQuarantined && hasDiscarded && recoveredList.count == 1 && studioLoadOK
            return CaseRecord(
                name: "REC-08 synthetic-crash-reconcile", passed: passed,
                details:
                    "recovered=\(hasRecovered) quarantined=\(hasQuarantined) discarded=\(hasDiscarded) studioOK=\(studioLoadOK)"
            )
        }

        private static func writeSyntheticRecordingStage(at bundleURL: URL, includeManifest: Bool) async throws {
            try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
            let writer = MP4FileWriter()
            try writer.start(
                url: bundleURL.appendingPathComponent(SourceBundleLayout.screenTrack),
                width: 64, height: 64, frameRate: .fps30, codec: .h264)
            for index in 0..<5 {
                if let pixels = PixelBufferConvert.solid(width: 64, height: 64, red: 40, green: 120, blue: 200) {
                    for _ in 0..<50 {
                        if writer.append(pixels, at: .init(value: Int64(index), timescale: 30)) {
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                }
            }
            _ = try await writer.finish()
            if includeManifest {
                let manifest = SourceBundleManifest(
                    target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
                    outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 0.15)
                try JSONEncoder().encode(manifest).write(
                    to: bundleURL.appendingPathComponent(SourceBundleLayout.manifestFilename))
            }
            try JSONEncoder().encode(EventJournalDocument()).write(
                to: bundleURL.appendingPathComponent(SourceBundleLayout.journalFilename))
            try Data(#"{"startedAt":"smoke"}"#.utf8).write(
                to: bundleURL.appendingPathComponent(SourceBundleLayout.inProgressMarker))
        }
    }
#endif
