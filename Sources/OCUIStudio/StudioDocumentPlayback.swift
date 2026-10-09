import AVFoundation
import Foundation
import OCCore
import OCDesign
import OCRecording
import OCStudio

/// Transport, proxy preview, export-sheet, and save behavior for one
/// open Studio document. Undoable edits stay on the main model.
@MainActor
extension StudioDocumentModel {
    // MARK: - Transport

    public func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func play() {
        guard timelineDuration > 0 else {
            return
        }
        if playhead >= timelineDuration {
            playhead = 0
        }
        isPlaying = true
        startAudioPreview()
        playbackTimer?.invalidate()
        let interval = min(frameInterval, 1 / 30)
        playbackTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPlayback(by: interval) }
        }
    }

    public func pause() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
        audioPreviewTask?.cancel()
        audioPreviewTask = nil
        audioPlayer?.pause()
        audioPlayer = nil
    }

    private func tickPlayback(by interval: Double) {
        guard isPlaying else {
            return
        }
        playhead += interval
        if playhead >= timelineDuration {
            pause()
            playhead = timelineDuration
        }
        requestPreview()
    }

    public func step(byFrames frames: Int) {
        pause()
        playhead = min(max(playhead + Double(frames) * frameInterval, 0), timelineDuration)
        requestPreview()
    }

    public func seek(to time: Double) {
        playhead = min(max(time, 0), timelineDuration)
        requestPreview()
    }

    func clampPlayhead() {
        playhead = min(max(playhead, 0), timelineDuration)
    }

    // MARK: - Preview

    public func configurePreview(screenURL: URL, cameraURL: URL?) {
        Task {
            await previewService.configure(
                providers: StudioPreviewService.PreviewProviders(screenURL: screenURL, cameraURL: cameraURL))
            requestPreview()
        }
    }

    /// Requests a proxy frame; stale generations discard. Every
    /// decision edit and every transport move funnels through here.
    /// The preview journal carries the same smoothing the export
    /// captures (VED-04: the slider must move what the user sees).
    public func requestPreview() {
        previewIsStale = true
        previewTask?.cancel()
        let document = document
        let journal = effectiveJournal(forPreview: document)
        let playhead = playhead
        previewTask = Task {
            let generation = await previewService.nextGeneration()
            guard
                let image = await previewService.frame(
                    document: document, journal: journal, timelineTime: playhead, generation: generation),
                !Task.isCancelled
            else {
                return
            }
            previewImage = image
            previewIsStale = false
        }
    }

    /// Preview/export parity: smoothing applies once per journal use,
    /// with the same code path `StudioExportRevision.capture` uses.
    public func effectiveJournal(forPreview document: StudioProjectDocument) -> EventJournal {
        guard document.cursor.smoothing > 0 else {
            return journal
        }
        return EventJournal(
            document: EventJournalDocument(
                events: CursorSmoothing.smooth(events: journal.events, strength: document.cursor.smoothing)))
    }

    /// Plays the mixed-audio window under the playhead through the
    /// same gain map as export (bounded 30s clip, temp file).
    private func startAudioPreview() {
        // Implemented by the host through `audioClipProvider`: the
        // model owns transport, the host owns file URLs.
        guard let provider = audioClipProvider, let packageURL else {
            return
        }
        let document = document
        let playhead = playhead
        audioPreviewTask?.cancel()
        audioPreviewTask = Task {
            do {
                let url = try await provider(document, packageURL, playhead)
                guard !Task.isCancelled else {
                    return
                }
                audioPlayer = AVPlayer(url: url)
                audioPlayer?.play()
            } catch {
                audioPlayer = nil
            }
        }
    }

    // MARK: - Export

    /// Creates and wires an independent export operation (VED-08).
    public func makeExportModel() -> StudioExportModel {
        let export = StudioExportModel()
        export.prepareExport = exportPreparation
        exportModel = export
        return export
    }

    /// Presents export controls; an in-flight operation is reused instead
    /// of replaced when the toolbar or File-menu command runs again.
    public func requestExport() {
        let export = exportModel?.isExporting == true ? exportModel : makeExportModel()
        if let export { onPresentExport?(export) }
    }

    // MARK: - Save

    public func save() {
        do {
            try onSave?(document)
            savedDocument = document
        } catch let error as OCError {
            presentedError = ErrorPresentation.present(error)
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .projectCorrupt))
        }
    }

    public func markSaved() {
        savedDocument = document
    }
}
