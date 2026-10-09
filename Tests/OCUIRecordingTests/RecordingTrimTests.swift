import Testing

@testable import OCUIRecording

@Suite struct TrimPanelModelTests {
    @Test @MainActor func fullRangeByDefault() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        #expect(model.startSeconds == 0)
        #expect(model.endSeconds == 10)
        #expect(model.isFullRange)
        #expect(model.primaryLabel == OCRecordingStrings.trimApply)
    }

    @Test @MainActor func importPrimaryLabel() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: true)
        #expect(model.primaryLabel == OCRecordingStrings.trimImport)
    }

    @Test @MainActor func subrangeIsNotFull() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        model.startSeconds = 1
        model.endSeconds = 9
        #expect(!model.isFullRange)
    }

    @Test @MainActor func clampOrdersInvertedRange() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        model.startSeconds = 8
        model.endSeconds = 2
        model.clampRange()
        #expect(model.endSeconds - model.startSeconds >= TrimPanelModel.fullRangeEpsilon)
        #expect(model.startSeconds >= 0)
        #expect(model.endSeconds <= 10)
    }

    @Test @MainActor func clampKeepsRangeInDuration() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        model.startSeconds = -5
        model.endSeconds = 99
        model.clampRange()
        #expect(model.startSeconds == 0)
        #expect(model.endSeconds == 10)
        #expect(model.isFullRange)
    }

    @Test @MainActor func cancelIdleCallsOnCancel() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        var cancelled = false
        model.onCancel = { cancelled = true }
        model.cancel()
        #expect(cancelled)
        #expect(!model.cancelRequested)
    }

    @Test @MainActor func cancelTrimmingRequestsCancel() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        var cancelled = false
        model.onCancel = { cancelled = true }
        model.setTrimming(true)
        model.cancel()
        #expect(model.cancelRequested)
        #expect(cancelled)
    }

    @Test @MainActor func progressClampsToUnit() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        model.setTrimming(true)
        #expect(model.progress == 0)
        model.setProgress(99)
        #expect(model.progress == 1)
        model.setProgress(-1)
        #expect(model.progress == 0)
    }

    @Test @MainActor func trimReportsClampedRange() {
        let model = TrimPanelModel(filename: "clip.mp4", durationSeconds: 10, isImport: false)
        var reported: (Double, Double)?
        model.onTrim = { reported = ($0, $1) }
        model.startSeconds = 2
        model.endSeconds = 4
        model.trim()
        #expect(reported?.0 == 2)
        #expect(reported?.1 == 4)
    }
}
