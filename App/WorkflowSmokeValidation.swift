#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCRecording
    import OCSettings
    import OCStudio
    import OCUIRecording
    import OCUIStudio

    private actor WorkflowRecordingSource: ScreenSource {
        nonisolated let frames = AsyncStream<VideoFrame> { $0.finish() }
        private(set) var starts = 0
        func start() async throws { starts += 1 }
        func stop() async {}
    }

    @MainActor
    private final class WorkflowOperationGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var released = false
        private(set) var waiting = false
        func suspend() async {
            guard !released else { return }
            waiting = true
            await withCheckedContinuation { continuation = $0 }
        }
        func release() {
            released = true
            continuation?.resume()
            continuation = nil
        }
    }

    extension WorkflowSmoke {
        static func recordingChromeCase(display: DisplaySnapshot) async throws -> CaseRecord {
            let bounds = CGRect(
                x: display.visibleFrame.minX + 100, y: display.visibleFrame.minY + 100, width: 700, height: 500)
            let hud = RecordingHUDController()
            hud.show(model: RecordingHUDModel(), position: .bottomRight, within: bounds)
            let camera = CameraBubbleController()
            let model = CameraBubbleModel(shape: .square, mirrored: false)
            camera.show(model: model, within: bounds, position: .topLeft)
            defer {
                hud.hide()
                camera.hide()
            }
            await settle()
            guard let initial = camera.visibleFrame, let hudFrame = hud.visibleFrame else {
                throw OCError(code: .internalInvariant, details: ["case": "recording-chrome-missing"])
            }
            hud.reposition(.topLeft)
            model.drag(by: CGVector(dx: 20, dy: 30))
            await settle()
            let moved = camera.visibleFrame ?? .zero
            let translated = abs(moved.minX - initial.minX - 20) < 1 && abs(moved.minY - initial.minY + 30) < 1
            let inBounds =
                bounds.contains(hudFrame) && bounds.contains(hud.visibleFrame ?? .zero) && bounds.contains(moved)
            return CaseRecord(
                name: "REC-06/11 recorded-display-chrome", passed: translated && inBounds,
                details:
                    "Explicit target bounds honored through show/reposition; camera moved by 20/-30 points without recentering"
            )
        }

        static func recordingStartupOwnershipCase(resultDir: URL) async -> CaseRecord {
            let session = SessionController(
                settings: SettingsStore(backend: InMemorySettingsBackend()),
                permissions: PermissionService(backend: WorkflowPermissionBackend()),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("lifecycle-files")))
            let source = WorkflowRecordingSource()
            let run = validationRun(source: source, root: resultDir)
            session.recordingRun = run
            session.phase = .recording
            let lease = WorkflowOperationGate()
            let start = Task { @MainActor in
                await session.startRecordingService(run: run) {
                    await lease.suspend()
                    return nil
                }
            }
            let waiting = await wait { lease.waiting }
            await session.teardownRecording(expected: run)
            let replacement = validationRun(source: WorkflowRecordingSource(), root: resultDir)
            session.recordingRun = replacement
            session.phase = .recording
            lease.release()
            await start.value
            let preserved = session.recordingRun === replacement
            let starts = await source.starts
            // Queue an abort, then supersede it before its Task executes.
            session.abortRecording(with: OCError(code: .recordingCancelled), expected: replacement)
            let newest = validationRun(source: WorkflowRecordingSource(), root: resultDir)
            session.recordingRun = newest
            await settle()
            let queuedAbortSafe = session.recordingRun === newest
            await session.teardownRecording(expected: newest)
            return CaseRecord(
                name: "REC-10 suspended-start-ownership",
                passed: waiting && preserved && starts == 0 && queuedAbortSafe,
                details: "Superseded lease startup never started sources; a queued old abort preserved the newer run")
        }

        private static func validationRun(source: WorkflowRecordingSource, root: URL) -> RecordingRun {
            let service = RecordingService(
                config: RecordingConfig(target: .display(displayID: 1)), geometry: OutputGeometry(), screen: source,
                stagingRoot: root.appendingPathComponent("lifecycle-staging"),
                retainedRoot: root.appendingPathComponent("lifecycle-sources"))
            return RecordingRun(
                service: service, hud: RecordingHUDController(), hudModel: RecordingHUDModel(),
                applier: LiveEnvironmentApplier(), selection: RecordingSetupSelection(countdownSeconds: 0),
                cameraDecision: CameraEditDecision(), cameraOutputWidth: 320, cameraOutputHeight: 180)
        }

        static func independentStudioExportCase(resultDir: URL) async throws -> CaseRecord {
            let model = validationStudioModel(duration: 10)
            let exports = StudioExportCoordinator()
            let controller = StudioWindowController(model: model, title: StudioStrings.exportTitle, exports: exports)
            let gate = WorkflowOperationGate()
            model.exportPreparation = {
                { _, _, progress, _ in
                    progress(0.5)
                    await gate.suspend()
                    return StudioHardware.EncoderReport(codec: .h264, backend: .software)
                }
            }
            controller.show()
            model.requestExport()
            guard let export = model.exportModel, let controls = exports.window(for: export.id) else {
                throw OCError(code: .internalInvariant, details: ["case": "export-controls-missing"])
            }
            defer {
                controller.window.orderOut(nil)
                controls.orderOut(nil)
            }
            export.destination = resultDir.appendingPathComponent("export-ownership-fixture.mp4")
            export.start()
            let running = await wait { gate.waiting }
            model.set(\.cursor.scale, to: 2, label: "cursor")
            controls.close()
            let hiddenRunning = export.isExporting && !controls.isVisible
            model.requestExport()
            let independent = controller.window.attachedSheet == nil && !controls.isSheet && controls.isVisible
            gate.release()
            let complete = await wait { export.isFinished && !export.isExporting }
            controls.close()
            return CaseRecord(
                name: "VED-08 independent-export-controls",
                passed: running && hiddenRunning && independent && complete && model.document.cursor.scale == 2,
                details:
                    "Document edits remained available; controls hid/reopened during export without cancelling or replacing the job"
            )
        }

        static func longStudioTimelineCase() async -> CaseRecord {
            let model = validationStudioModel(duration: 1800)
            let controller = StudioWindowController(model: model, title: StudioStrings.timelineTrim)
            controller.show()
            defer {
                model.pause()
                controller.window.orderOut(nil)
            }
            await settle()
            guard let scroll = widestScroll(in: controller.window.contentView) else {
                return CaseRecord(
                    name: "VED-02 long-timeline-viewport", passed: false, details: "No native timeline viewport")
            }
            let contentWidth = scroll.documentView?.frame.width ?? 0
            model.seek(to: 1200)
            model.isPlaying = true
            await settle()
            let origin = scroll.documentVisibleRect.minX
            return CaseRecord(
                name: "VED-02 long-timeline-viewport",
                passed: contentWidth >= 1800 * model.pointsPerSecond && origin > 10_000,
                details:
                    "30-minute canvas width \(contentWidth); viewport followed the 20-minute playhead to x=\(origin)")
        }

        private static func validationStudioModel(duration: Double) -> StudioDocumentModel {
            StudioDocumentModel(
                document: StudioProjectDocument(
                    source: StudioSource(
                        kind: .flatImport, files: StudioSourceFiles(screen: "screen.mp4"), width: 320,
                        height: 180, duration: duration, frameRate: 30),
                    segments: [StudioSegment(sourceStart: 0, sourceEnd: duration)]),
                journal: EventJournal(document: EventJournalDocument(events: [])),
                capabilities: StudioCapabilities(
                    hasJournal: false, hasCamera: false, hasMic: false,
                    hasSystemAudio: false, hasMixedAudio: false))
        }

        private static func widestScroll(in view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            let candidates =
                view.subviews.compactMap { widestScroll(in: $0) } + ((view as? NSScrollView).map { [$0] } ?? [])
            return candidates.max { ($0.documentView?.frame.width ?? 0) < ($1.documentView?.frame.width ?? 0) }
        }
    }
#endif
