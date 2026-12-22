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
        playGeneration += 1
        let generation = playGeneration
        playbackTimer?.invalidate()
        playbackTimer = nil
        audioPreviewTask?.cancel()
        audioPreviewTask = nil
        audioPlayer?.pause()
        audioPlayer = nil
        cleanupAudioClip()
        if let provider = audioClipProvider, let packageURL {
            let document = document
            let startTime = playhead
            audioPreviewTask = Task {
                do {
                    let url = try await provider(document, packageURL, startTime)
                    guard !Task.isCancelled, isPlaying, playGeneration == generation else {
                        try? FileManager.default.removeItem(at: url)
                        return
                    }
                    activeAudioClipURL = url
                    audioPlayer = AVPlayer(url: url)
                    audioPlayer?.play()
                } catch {
                    audioPlayer = nil
                }
                guard isPlaying, playGeneration == generation else {
                    return
                }
                startPlaybackTimer()
            }
        } else {
            startPlaybackTimer()
        }
    }

    private func startPlaybackTimer() {
        playbackTimer?.invalidate()
        let interval = min(frameInterval, 1 / 30)
        playbackTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPlayback(by: interval) }
        }
    }

    public func pause() {
        isPlaying = false
        playGeneration += 1
        playbackTimer?.invalidate()
        playbackTimer = nil
        audioPreviewTask?.cancel()
        audioPreviewTask = nil
        audioPlayer?.pause()
        audioPlayer = nil
        cleanupAudioClip()
    }

    public func cleanupAudioClip() {
        if let url = activeAudioClipURL {
            try? FileManager.default.removeItem(at: url)
            activeAudioClipURL = nil
        }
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

    public func configurePreview(
        screenURL: URL,
        cameraURL: URL?,
        backgroundAssets: [String: CGImage] = [:]
    ) {
        if !backgroundAssets.isEmpty {
            backgroundImages = backgroundAssets
        }
        let images = backgroundImages
        Task {
            await previewService.configure(
                providers: StudioPreviewService.PreviewProviders(
                    screenURL: screenURL, cameraURL: cameraURL, backgroundAssets: images))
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
    /// caching the result until smoothing strength or journal count changes.
    public func effectiveJournal(forPreview document: StudioProjectDocument) -> EventJournal {
        let strength = document.cursor.smoothing
        guard strength > 0 else {
            return journal
        }
        if let cached = cachedSmoothedJournal,
            cachedSmoothedStrength == strength,
            cachedSmoothedCount == journal.events.count
        {
            return cached
        }
        let smoothed = EventJournal(
            document: EventJournalDocument(
                events: CursorSmoothing.smooth(events: journal.events, strength: strength)))
        cachedSmoothedStrength = strength
        cachedSmoothedCount = journal.events.count
        cachedSmoothedJournal = smoothed
        return smoothed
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

    @discardableResult
    public func save() -> Bool {
        do {
            try onSave?(document)
            savedDocument = document
            pendingBackgroundAssets.removeAll()
            return true
        } catch let error as OCError {
            presentedError = ErrorPresentation.present(error)
            return false
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .projectCorrupt))
            return false
        }
    }

    public func markSaved() {
        savedDocument = document
        pendingBackgroundAssets.removeAll()
    }
}
