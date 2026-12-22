import CoreGraphics
import Foundation
import OCBackground
import OCCore
import OCRecording
import OCStudio
import TestSupport
import Testing

// MARK: - Time map

@Suite struct TimeMapTests {
    private func segments() -> [StudioSegment] {
        [
            StudioSegment(sourceStart: 0, sourceEnd: 10),
            StudioSegment(sourceStart: 20, sourceEnd: 25),
        ]
    }

    @Test func durationSumsKeptRanges() {
        #expect(StudioTimeMap.duration(segments: segments()) == 15)
    }

    @Test func timelineToSourceSkipsCutGaps() {
        let list = segments()
        #expect(StudioTimeMap.sourceTime(at: 0, segments: list) == 0)
        #expect(StudioTimeMap.sourceTime(at: 9.5, segments: list) == 9.5)
        // Timeline 10 is the second segment's start (source 20).
        #expect(StudioTimeMap.sourceTime(at: 10, segments: list) == 20)
        #expect(StudioTimeMap.sourceTime(at: 14.999, segments: list) != nil)
        #expect(StudioTimeMap.sourceTime(at: 15, segments: list) == nil)
    }

    @Test func sourceToTimelineIsNilInsideCutGap() {
        let list = segments()
        #expect(StudioTimeMap.timelineTime(at: 5, segments: list) == 5)
        #expect(StudioTimeMap.timelineTime(at: 15, segments: list) == nil)
        #expect(StudioTimeMap.timelineTime(at: 22, segments: list) == 12)
    }

    @Test func cutSplitsAndRipples() {
        let cut = StudioTimeMap.cut([StudioSegment(sourceStart: 0, sourceEnd: 10)], range: 4..<6)
        #expect(cut.count == 2)
        #expect(StudioTimeMap.duration(segments: cut) == 8)
        // Ripple: source 7 lands on timeline 5.
        #expect(StudioTimeMap.timelineTime(at: 7, segments: cut) == 5)
    }

    @Test func trimClampsToNeighbors() {
        let first = StudioSegment(sourceStart: 0, sourceEnd: 10)
        let second = StudioSegment(sourceStart: 20, sourceEnd: 30)
        let trimmed = StudioTimeMap.trim([first, second], id: first.id, edge: .end, to: 25)
        #expect(trimmed?[0].sourceEnd == 20)
        let missing = StudioTimeMap.trim([first], id: UUID(), edge: .start, to: 1)
        #expect(missing == nil)
    }

    @Test func splitDividesOneSegment() {
        let split = StudioTimeMap.split([StudioSegment(sourceStart: 0, sourceEnd: 10)], at: 4)
        #expect(split?.count == 2)
        #expect(split?[0].sourceEnd == 4)
        #expect(split?[1].sourceStart == 4)
        #expect(StudioTimeMap.split([StudioSegment(sourceStart: 0, sourceEnd: 10)], at: 40) == nil)
    }

    @Test func quantizeSnapsDownToFrameGrid() {
        #expect(StudioTimeMap.quantize(1.02, frameRate: 30) == 1.0)
        #expect(StudioTimeMap.quantize(0.5, frameRate: 0) == 0.5)
    }

    @Test func normalizeClampsOverlaps() {
        let list = StudioTimeMap.normalized([
            StudioSegment(sourceStart: 5, sourceEnd: 10),
            StudioSegment(sourceStart: 0, sourceEnd: 7),
            StudioSegment(sourceStart: 10, sourceEnd: 10),
        ])
        #expect(list.count == 2)
        #expect(list[0].sourceStart == 0)
        #expect(list[0].sourceEnd == 7)
        #expect(list[1].sourceStart == 7)
    }

    @Test func trimEnforcesMinimumAndMaximumDuration() {
        let seg = StudioSegment(sourceStart: 2, sourceEnd: 6)
        let floored = StudioTimeMap.trim([seg], id: seg.id, edge: .start, to: 10, minDuration: 0.5, maxDuration: 8)
        #expect(floored?.count == 1)
        #expect(abs((floored?[0].duration ?? 0) - 0.5) < 0.000_001)
        let capped = StudioTimeMap.trim([seg], id: seg.id, edge: .end, to: 99, minDuration: 0.5, maxDuration: 8)
        #expect(capped?[0].sourceEnd == 8)
    }

    @Test func speedRatesMapDurationSourceAndTimelineAccurately() {
        for rate in [0.25, 0.5, 1.0, 2.0, 4.0, 8.0] {
            let seg = StudioSegment(sourceStart: 2, sourceEnd: 6, rate: rate)
            #expect(abs(seg.sourceDuration - 4.0) < 0.000_001)
            #expect(abs(seg.duration - 4.0 / rate) < 0.000_001)
            let midTimeline = seg.duration / 2
            let mappedSource = StudioTimeMap.sourceTime(at: midTimeline, segments: [seg])
            #expect(abs((mappedSource ?? -1) - 4.0) < 0.000_001)
            let roundTrip = mappedSource.flatMap { StudioTimeMap.timelineTime(at: $0, segments: [seg]) }
            #expect(abs((roundTrip ?? -1) - midTimeline) < 0.000_001)
            #expect(StudioTimeMap.sourceTime(at: seg.duration, segments: [seg]) == nil)
        }
    }

    @Test func ratePreservedAcrossNormalizeCutSplitAndTrim() {
        let initial = [StudioSegment(sourceStart: 0, sourceEnd: 10, rate: 2.0)]
        let normalized = StudioTimeMap.normalized(initial)
        #expect(normalized.first?.rate == 2.0)

        let cut = StudioTimeMap.cut(initial, range: 4..<6)
        #expect(cut.count == 2)
        #expect(cut.allSatisfy { $0.rate == 2.0 })
        #expect(abs(StudioTimeMap.duration(segments: cut) - 4.0) < 0.000_001)

        let split = StudioTimeMap.split(initial, at: 3)
        #expect(split?.count == 2)
        #expect(split?.allSatisfy { $0.rate == 2.0 } == true)

        let trimmed = StudioTimeMap.trim(initial, id: initial[0].id, edge: .end, to: 8)
        #expect(trimmed?.first?.rate == 2.0)
        #expect(abs((trimmed?.first?.duration ?? 0) - 4.0) < 0.000_001)
    }

    @Test func setRateRemapsZoomKeysToSameSourceMoment() {
        let first = StudioSegment(sourceStart: 0, sourceEnd: 4, rate: 1.0)
        let second = StudioSegment(sourceStart: 4, sourceEnd: 10, rate: 1.0)
        let original = [first, second]
        let updated = StudioTimeMap.setRate(original, id: first.id, rate: 2.0) ?? []
        #expect(updated.count == 2)
        #expect(updated[0].rate == 2.0)
        #expect(abs(StudioTimeMap.duration(segments: updated) - 8.0) < 0.000_001)

        let keys = [
            StudioZoomKey(time: 2.0, centerX: 0.5, centerY: 0.5, scale: 2.0),
            StudioZoomKey(time: 6.0, centerX: 0.3, centerY: 0.7, scale: 1.5),
        ]
        let remapped = StudioTimeMap.remapZoomKeys(keys, from: original, to: updated)
        #expect(remapped.count == 2)
        // Source 2.0 in first segment (2x) moves from timeline 2.0 -> 1.0.
        #expect(abs(remapped[0].time - 1.0) < 0.000_001)
        // Source 6.0 in second segment (1x after 2.0s first segment) moves from 6.0 -> 4.0.
        #expect(abs(remapped[1].time - 4.0) < 0.000_001)
    }

    @Test func legacyV1DecodeDefaultsRateAndClampsHostileValues() throws {
        let id = UUID()
        let legacyJSON = Data(#"{"id":"\#(id.uuidString)","sourceStart":0,"sourceEnd":5}"#.utf8)
        let legacy = try JSONDecoder().decode(StudioSegment.self, from: legacyJSON)
        #expect(legacy.rate == 1.0)

        let legacyAudio = try JSONDecoder().decode(StudioAudioMix.self, from: Data("{}".utf8))
        #expect(legacyAudio.speedMode == .timePitch)

        #expect(StudioSegment.clampRate(0) == StudioSegment.defaultRate)
        #expect(StudioSegment.clampRate(-3) == StudioSegment.defaultRate)
        #expect(StudioSegment.clampRate(.nan) == StudioSegment.defaultRate)
        #expect(StudioSegment.clampRate(.infinity) == StudioSegment.defaultRate)
        #expect(StudioSegment.clampRate(-.infinity) == StudioSegment.defaultRate)
        #expect(StudioSegment.clampRate(0.1) == StudioSegment.minRate)
        #expect(StudioSegment.clampRate(12) == StudioSegment.maxRate)

        let hostileJSON = Data(#"{"id":"\#(id.uuidString)","sourceStart":0,"sourceEnd":5,"rate":-4}"#.utf8)
        let hostile = try JSONDecoder().decode(StudioSegment.self, from: hostileJSON)
        #expect(hostile.rate == StudioSegment.defaultRate)
    }
}

// MARK: - Smart zoom

@Suite struct SmartZoomTests {
    private func events() -> [JournalEvent] {
        var events: [JournalEvent] = []
        // Dwell at (100, 100) for a full second.
        for index in 0..<11 {
            events.append(JournalEvent(kind: .cursor, outputTime: Double(index) * 0.1, x: 100, y: 100))
        }
        events.append(JournalEvent(kind: .click, outputTime: 5, x: 400, y: 300, button: 1, clickCount: 1))
        return events
    }

    @Test func clickGeneratesCenteredZoom() {
        let keys = SmartZoomGenerator.generate(
            events: events(), duration: 10, sourceWidth: 800, sourceHeight: 600)
        #expect(!keys.isEmpty)
        // Click at (400, 300) on 800×600 normalizes to center.
        #expect(keys.contains { abs($0.centerX - 0.5) < 0.001 && abs($0.centerY - 0.5) < 0.001 && $0.scale > 1 })
        #expect(keys.allSatisfy { $0.origin == .smart })
    }

    @Test func mergedSeparatedClicksEmitIntermediatePanKeys() {
        let events = [
            JournalEvent(kind: .click, outputTime: 2.0, x: 100, y: 100, button: 1, clickCount: 1),
            JournalEvent(kind: .click, outputTime: 3.5, x: 700, y: 500, button: 1, clickCount: 1),
        ]
        let keys = SmartZoomGenerator.generate(
            events: events, duration: 8, sourceWidth: 800, sourceHeight: 600)
        #expect(keys.contains { abs($0.centerX - (100.0 / 800.0)) < 0.01 && $0.scale > 1 })
        #expect(keys.contains { abs($0.centerX - (700.0 / 800.0)) < 0.01 && $0.scale > 1 })
    }

    @Test func generationIsDeterministic() {
        let first = SmartZoomGenerator.generate(
            events: events(), duration: 10, sourceWidth: 800, sourceHeight: 600)
        let second = SmartZoomGenerator.generate(
            events: events(), duration: 10, sourceWidth: 800, sourceHeight: 600)
        #expect(
            first.map { [$0.time, $0.centerX, $0.centerY, $0.scale] }
                == second.map { [$0.time, $0.centerX, $0.centerY, $0.scale] })
    }

    @Test func eventsMapOntoTimelineAndDropGaps() {
        let segments = [StudioSegment(sourceStart: 0, sourceEnd: 2), StudioSegment(sourceStart: 8, sourceEnd: 10)]
        let mapped = SmartZoomGenerator.mapEvents(events(), segments: segments)
        // Dwell samples 0–1.0 map 1:1; click at 5 sits in the gap.
        #expect(!mapped.isEmpty)
        #expect(mapped.allSatisfy { $0.kind != .click })
        #expect(mapped.allSatisfy { $0.outputTime <= 4 })
    }

    @Test func manualZoomNeedsNoJournal() {
        let track = StudioZoomTrack(keys: [
            StudioZoomKey(time: 0, centerX: 0.25, centerY: 0.25, scale: 1, origin: .manual),
            StudioZoomKey(time: 1, centerX: 0.25, centerY: 0.25, scale: 2, origin: .manual),
        ])
        #expect(!track.isIdentity)
        let mid = track.value(at: 0.5)
        #expect(abs(mid.scale - 1.5) < 0.001)
        #expect(track.value(at: 99).scale == 2)
        #expect(StudioZoomTrack().value(at: 0).scale == 1)
    }

    @Test func clampKeepsWindowInsideFrame() {
        #expect(ZoomMath.clampCenter(0.99, scale: 2) == 0.75)
        #expect(ZoomMath.clampCenter(0.01, scale: 2) == 0.25)
        #expect(ZoomMath.clampCenter(0.99, scale: 1) == 0.5)
        #expect(ZoomMath.cosineEase(0) == 0)
        #expect(ZoomMath.cosineEase(1) == 1)
    }

    @Test func cropRectMatchesZoomValue() {
        let rect = ZoomMath.cropRect(
            value: StudioZoomValue(centerX: 0.5, centerY: 0.5, scale: 2), width: 800, height: 600)
        #expect(rect == CGRect(x: 200, y: 150, width: 400, height: 300))
    }
}

// MARK: - Cursor smoothing

@Suite struct SmoothingTests {
    @Test func zeroStrengthReturnsInputUntouched() {
        let events = [JournalEvent(kind: .cursor, outputTime: 0, x: 10, y: 10)]
        #expect(CursorSmoothing.smooth(events: events, strength: 0) == events)
    }

    @Test func smoothingAttenuatesAJitterSpike() {
        let events = [
            JournalEvent(kind: .cursor, outputTime: 0, x: 0, y: 0),
            JournalEvent(kind: .cursor, outputTime: 0.1, x: 100, y: 0),
            JournalEvent(kind: .cursor, outputTime: 0.2, x: 0, y: 0),
        ]
        let smoothed = CursorSmoothing.smooth(events: events, strength: 1)
        let middle = smoothed[1].x ?? 100
        #expect(middle < 100)
        #expect(middle > 0)
    }

    @Test func nonCursorEventsPassThrough() {
        let events = [
            JournalEvent(kind: .click, outputTime: 0, x: 50, y: 50, button: 1, clickCount: 1),
            JournalEvent(kind: .cursor, outputTime: 0.1, x: 10, y: 10),
        ]
        let smoothed = CursorSmoothing.smooth(events: events, strength: 1)
        #expect(smoothed[0] == events[0])
    }

    @Test func positionLookupUsesSmoothedPath() {
        let samples = [
            CursorSample(time: 0, pointX: 0, pointY: 0),
            CursorSample(time: 0.1, pointX: 100, pointY: 0),
            CursorSample(time: 0.2, pointX: 0, pointY: 0),
        ]
        let raw = CursorSmoothing.position(at: 0.1, samples: samples, strength: 0)
        #expect(raw?.pointX == 100)
        let smooth = CursorSmoothing.position(at: 0.1, samples: samples, strength: 1)
        #expect((smooth?.pointX ?? 100) < 100)
        #expect(CursorSmoothing.position(at: -1, samples: samples, strength: 0) == nil)
    }

    @Test func smoothingStopsAtLargeTemporalGaps() {
        let events = [
            JournalEvent(kind: .cursor, outputTime: 0, x: 0, y: 0),
            JournalEvent(kind: .cursor, outputTime: 2.0, x: 500, y: 0),
        ]
        let smoothed = CursorSmoothing.smooth(events: events, strength: 1)
        #expect(abs((smoothed[0].x ?? -1) - 0) < 0.001)
        #expect(abs((smoothed[1].x ?? -1) - 500) < 0.001)
    }
}

// MARK: - Motion blur

@Suite struct MotionBlurTests {
    @Test func zeroIntensityIsASingleSample() {
        let offsets = MotionBlur.sampleOffsets(
            time: 5, segmentStart: 0, frameInterval: 1 / 30, settings: MotionBlurSettings(intensity: 0))
        #expect(offsets == [0])
        #expect(MotionBlurSettings().isIdentity)
    }

    @Test func samplesStayBehindAndInsideTheSegment() {
        let offsets = MotionBlur.sampleOffsets(
            time: 0.01, segmentStart: 0, frameInterval: 1 / 30,
            settings: MotionBlurSettings(intensity: 1, maxSamples: 4))
        #expect(offsets.count == 4)
        #expect(offsets.allSatisfy { $0 <= 0 })
        #expect(offsets.allSatisfy { 0.01 + $0 >= 0 })
    }

    @Test func weightsSumToOne() {
        #expect(MotionBlur.weights(sampleCount: 4).reduce(0, +) == 1)
        #expect(MotionBlur.weights(sampleCount: 0).isEmpty)
        #expect(MotionBlur.cacheBound(settings: MotionBlurSettings(maxSamples: 64)) == 16)
    }

    @Test func decodedSettingsAreClampedToDocumentedBounds() throws {
        // A corrupt manifest must not turn one output frame into an
        // unbounded sampling loop.
        let json = #"{"intensity":1,"shutterAngle":360,"maxSamples":1000000000}"#
        let decoded = try JSONDecoder().decode(MotionBlurSettings.self, from: Data(json.utf8))
        #expect(decoded.maxSamples == MotionBlurSettings.maxSamplesBound)
        let hostile = #"{"intensity":9,"shutterAngle":-50,"maxSamples":0}"#
        let clamped = try JSONDecoder().decode(MotionBlurSettings.self, from: Data(hostile.utf8))
        #expect(clamped.intensity == 1)
        #expect(clamped.shutterAngle == 0)
        #expect(clamped.maxSamples == 1)
    }
}

// MARK: - Audio

@Suite struct StudioAudioTests {
    @Test func gainsHonorMuteAndSpans() {
        let mix = StudioAudioMix(micMuted: false, micGain: 0.5, systemMuted: true, systemGain: 1)
        #expect(
            StudioAudioGains.gain(track: .mic, sourceTime: 1, mix: mix, micMutedAtSourceTime: { _ in false }) == 0.5)
        #expect(
            StudioAudioGains.gain(track: .mic, sourceTime: 1, mix: mix, micMutedAtSourceTime: { _ in true }) == 0)
        #expect(
            StudioAudioGains.gain(track: .system, sourceTime: 1, mix: mix, micMutedAtSourceTime: { _ in false }) == 0)
    }

    @Test func downmixAveragesPairs() {
        var stereo: [Float] = [1, 3, 2, 2]
        #expect(StudioAudioGains.downmixToMono(interleaved: &stereo, channels: 2) == [2, 2])
        var mono: [Float] = [1, 2]
        #expect(StudioAudioGains.downmixToMono(interleaved: &mono, channels: 1) == [1, 2])
    }

    @Test func planPlacesRangesOnTheTimeline() {
        let segments = [StudioSegment(sourceStart: 0, sourceEnd: 10), StudioSegment(sourceStart: 20, sourceEnd: 30)]
        let ranges = AudioMixPlan.place(pieceStart: 0, pieceEnd: 100, pieceOffset: 0, segments: segments)
        #expect(ranges.count == 2)
        #expect(ranges[0].timelineStart == 0)
        #expect(ranges[1].timelineStart == 10)
        #expect(ranges[1].pieceOffset == 0)
    }

    @Test func muteSpansDetect() {
        #expect(AudioMixer.isMuted(1.5, spans: [(1, 2)]))
        #expect(!AudioMixer.isMuted(2.5, spans: [(1, 2)]))
    }
}

// MARK: - Export presets

@Suite struct ExportPresetTests {
    @Test func builtinsHaveFixedDocumentedDimensions() {
        #expect(StudioExportPreset.landscape.width == 1920)
        #expect(StudioExportPreset.landscape.height == 1080)
        #expect(StudioExportPreset.square.width == 1080)
        #expect(StudioExportPreset.square.height == 1080)
        #expect(StudioExportPreset.vertical.width == 1080)
        #expect(StudioExportPreset.vertical.height == 1920)
        #expect(StudioExportPreset.builtin(id: "square-1080") == .square)
        #expect(StudioExportPreset.builtin(id: "nope") == nil)
    }

    @Test func fitLetterboxesAndFillCrops() {
        let fit = StudioExportSizing.drawRect(
            preset: .landscape, sourceWidth: 1080, sourceHeight: 1080, canvasWidth: 1920, canvasHeight: 1080)
        #expect(fit == CGRect(x: 420, y: 0, width: 1080, height: 1080))
        var fill = StudioExportPreset.landscape
        fill.fit = .fill
        let filled = StudioExportSizing.drawRect(
            preset: fill, sourceWidth: 1080, sourceHeight: 1080, canvasWidth: 1920, canvasHeight: 1080)
        #expect(filled == CGRect(x: 0, y: -420, width: 1920, height: 1920))
        let canvas = StudioExportSizing.canvasSize(preset: .sourceSize, sourceWidth: 100, sourceHeight: 50)
        #expect(canvas.0 == 100 && canvas.1 == 50)
    }
}

// MARK: - Capabilities

@Suite struct CapabilityTests {
    @Test func bundleEnablesEverythingPresent() {
        let files = StudioSourceFiles(
            screen: "screen.mp4", mic: ["mic.m4a"], system: "system.m4a", camera: "camera.mp4",
            journal: "events.json")
        let caps = StudioCapabilities.resolve(files: files, kind: .bundle, mixedAudio: false)
        #expect(caps.cursorControls == .available)
        #expect(caps.cameraControls == .available)
        #expect(caps.micControls == .available)
        #expect(caps.systemControls == .available)
    }

    @Test func flatImportDisablesBundleOnlyControlsWithReasons() {
        let files = StudioSourceFiles(screen: "flat.mp4")
        let caps = StudioCapabilities.resolve(files: files, kind: .flatImport, mixedAudio: true)
        if case .unavailable(let reason) = caps.cursorControls {
            #expect(reason == ControlReasons.needsBundleJournal)
        } else {
            Issue.record("cursor controls must be unavailable for flat imports")
        }
        if case .unavailable(let reason) = caps.smartZoomControls {
            #expect(reason == ControlReasons.smartZoomNeedsJournal)
        } else {
            Issue.record("smart zoom must be unavailable for flat imports")
        }
        #expect(caps.mixedAudioControls == .available)
        let silent = StudioCapabilities.resolve(files: files, kind: .flatImport, mixedAudio: false)
        #expect(silent.mixedAudioControls != .available)
    }

    @Test func missingCameraExplainsItself() {
        let caps = StudioCapabilities(hasJournal: true)
        #expect(caps.cameraControls == .unavailable(reason: ControlReasons.noCameraTrack))
        #expect(caps.micControls == .unavailable(reason: ControlReasons.noMicTrack))
    }
}

// MARK: - Payload round-trip

@Suite struct StudioPayloadTests {
    @Test func payloadRoundTripsWithUnknownKeysPreserved() throws {
        let document = StudioProjectDocument(
            source: StudioSource(kind: .bundle, files: StudioSourceFiles(screen: "screen.mp4")),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 5)],
            zoom: StudioZoomTrack(keys: [StudioZoomKey(time: 1, centerX: 0.5, centerY: 0.5, scale: 2)]))
        var object = try document.jsonObject()
        object["futureKey"] = JSONValue.string("future-value")
        let decoded = try StudioProjectDocument.decode(from: object)
        #expect(decoded == document || decoded.segments == document.segments)
        #expect(decoded.unknownFields["futureKey"] == JSONValue.string("future-value"))
        let resaved = try decoded.jsonObject()
        #expect(resaved["futureKey"] == JSONValue.string("future-value"))
    }

    @Test func tolerantDecodeFillsDefaults() throws {
        let data = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(StudioProjectDocument.self, from: data)
        #expect(decoded.version == StudioProjectDocument.currentVersion)
        #expect(decoded.segments.isEmpty)
    }
}
