import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

@Suite struct RecordingGeometryTests {
    @Test func outputSizerCapsHeightAndPreservesAspect() {
        // 3024×1964 Retina source at the 1080p preset: height-capped.
        let size = OutputSizer.outputSize(
            sourceWidth: 3024, sourceHeight: 1964,
            preset: .balanced1080p30, retinaDownscale: false)
        #expect(size.height == 1080)
        #expect(size.width == 1664)
        #expect(size.width % 2 == 0)
    }

    @Test func outputSizerNeverUpscalesAndHonorsRetinaDownscale() {
        let small = OutputSizer.outputSize(
            sourceWidth: 640, sourceHeight: 480,
            preset: .balanced1080p30, retinaDownscale: false)
        #expect(small == (width: 640, height: 480))
        let downscaled = OutputSizer.outputSize(
            sourceWidth: 640, sourceHeight: 480,
            preset: .balanced1080p30, retinaDownscale: true)
        #expect(downscaled == (width: 320, height: 240))
    }

    @Test func outputSizerNormalizesOddAndTinySizes() {
        let size = OutputSizer.outputSize(
            sourceWidth: 7, sourceHeight: 5,
            preset: .balanced1080p30, retinaDownscale: false)
        #expect(size.width >= VideoCapability.minimumExtent)
        #expect(size.height >= VideoCapability.minimumExtent)
        #expect(size.width % 2 == 0)
        #expect(size.height % 2 == 0)
    }

    @Test func capabilityNormalizeFlagsPadding() {
        #expect(VideoCapability.normalize(width: 1920, height: 1080).padded == false)
        let odd = VideoCapability.normalize(width: 1919, height: 1079)
        #expect(odd.width == 1920)
        #expect(odd.height == 1080)
        #expect(odd.padded)
        let tiny = VideoCapability.normalize(width: 3, height: 2)
        #expect(tiny.width == VideoCapability.minimumExtent)
        #expect(tiny.padded)
    }

    @Test func baselineConfigsValidateOnTheRealWriter() async {
        await EncoderGate.run {
            let baseline = await VideoCapability.validate(
                width: 1920, height: 1080, frameRate: .fps30, codec: .h264)
            #expect(baseline.supported)
            let smooth = await VideoCapability.validate(
                width: 1920, height: 1080, frameRate: .fps60, codec: .h264)
            #expect(smooth.supported)
            // Cached verdicts are deterministic across calls.
            let again = await VideoCapability.validate(
                width: 1920, height: 1080, frameRate: .fps30, codec: .h264)
            #expect(again == baseline)
        }
    }

    @Test func oversizedConfigsRefuseWithReason() async {
        await EncoderGate.run {
            let verdict = await VideoCapability.validate(
                width: 8000, height: 4000, frameRate: .fps30, codec: .h264)
            #expect(!verdict.supported)
            #expect(verdict.reason == "exceeds-4k-uhd")
        }
    }

    @Test func geometryMapsDesktopPointsIntoOutputPixels() {
        let geometry = OutputGeometry(
            sourceWidth: 640, sourceHeight: 480,
            desktopOriginX: 100, desktopOriginY: 50,
            pixelsPerPoint: 2, cropPixels: CGRect(x: 20, y: 10, width: 600, height: 460))
        // Desktop (110, 55) → source (20, 10) → cropped (0, 0).
        let mapped = geometry.mapToOutput(desktopX: 110, desktopY: 55, factor: 0.5)
        #expect(mapped != nil)
        #expect(abs((mapped?.x ?? -1) - 0) < 0.001)
        #expect(abs((mapped?.y ?? -1) - 0) < 0.001)
        // Outside the crop: no mapping.
        #expect(geometry.mapToOutput(desktopX: 0, desktopY: 0, factor: 1) == nil)
    }

    @Test func scalerCropsAndScales() {
        guard
            let source = PixelBufferConvert.solid(width: 64, height: 64, red: 255, green: 0, blue: 0)
        else {
            Issue.record("synthetic buffer failed")
            return
        }
        let scaler = FrameScaler(
            cropPixels: CGRect(x: 0, y: 0, width: 32, height: 32),
            targetWidth: 16, targetHeight: 16)
        guard let scaled = scaler.scale(source) else {
            Issue.record("scale failed")
            return
        }
        #expect(CVPixelBufferGetWidth(scaled) == 16)
        #expect(CVPixelBufferGetHeight(scaled) == 16)
        // Identity scale preserves pixels.
        let identity = FrameScaler(targetWidth: 64, targetHeight: 64)
        #expect(identity.scale(source) != nil)
        // A no-crop identity request passes the buffer through without
        // the CPU copy round-trip: same object, zero extra traffic.
        let passthrough = identity.scale(source)
        #expect(passthrough === source, "matching size with no crop must not copy the frame")
    }

    @Test func pixelBufferRoundTripPreservesDimensions() {
        guard
            let buffer = PixelBufferConvert.solid(width: 48, height: 36, red: 10, green: 20, blue: 30),
            let image = PixelBufferConvert.toCGImage(buffer),
            let back = PixelBufferConvert.toPixelBuffer(image)
        else {
            Issue.record("round trip failed")
            return
        }
        #expect(image.width == 48)
        #expect(image.height == 36)
        #expect(CVPixelBufferGetWidth(back) == 48)
        #expect(CVPixelBufferGetHeight(back) == 36)
    }
}

/// Serialized: real encoder sessions (see RecordingServiceTests).
@Suite(.serialized) struct WriterTests {
    @Test func mp4WriterProducesPlayableFile() async throws {
        try await EncoderGate.run {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "oc-writer-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = MP4FileWriter()
            try writer.start(url: url, width: 320, height: 240, frameRate: .fps30, codec: .h264)
            for index in 0..<10 {
                guard
                    let pixels = PixelBufferConvert.solid(
                        width: 320, height: 240, red: UInt8(index * 20), green: 100, blue: 100)
                else {
                    Issue.record("synthetic buffer failed")
                    return
                }
                var attempts = 0
                while !writer.append(pixels, at: CMTime(value: Int64(index * 20), timescale: 600)) {
                    attempts += 1
                    if attempts > 200 || writer.hasFailed {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            #expect(!writer.hasFailed)
            _ = try await writer.finish()
            let info = try await MovieProbe.probe(url: url)
            #expect(info.pixelWidth == 320)
            #expect(info.pixelHeight == 240)
            #expect(info.durationSeconds > 0)
            #expect(info.byteCount > 0)
        }
    }

    @Test func audioWriterProducesPlayableTrack() async throws {
        try await EncoderGate.run {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "oc-writer-\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = AudioTrackWriter()
            try writer.start(url: url, sampleRate: 48_000, channels: 2)
            for index in 0..<10 {
                guard
                    let buffer = TestAudioBuffers.pcm(
                        frames: 1024, rate: 48_000, channels: 2,
                        pts: CMTime(value: CMTimeValue(index * 1024), timescale: 48_000),
                        value: 0.25)
                else {
                    Issue.record("synthetic audio failed")
                    return
                }
                var attempts = 0
                while !writer.append(buffer) {
                    attempts += 1
                    if attempts > 200 || writer.hasFailed {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            #expect(!writer.hasFailed)
            try await writer.finish()
            let duration = try await MovieProbe.probeAudio(url: url)
            #expect(duration > 0.15)
        }
    }

    @Test func writerCancelRemovesPartialFile() async throws {
        try await EncoderGate.run {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "oc-writer-\(UUID().uuidString).mp4")
            let writer = MP4FileWriter()
            try writer.start(url: url, width: 64, height: 64, frameRate: .fps30, codec: .h264)
            writer.cancel()
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func gifSessionRoundTripsFramesAndTiming() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-gif-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let session = try GIFEncodeSession(url: url, loopCount: 0)
        guard
            let pixels = PixelBufferConvert.solid(width: 64, height: 48, red: 255, green: 0, blue: 0),
            let image = PixelBufferConvert.toCGImage(pixels)
        else {
            Issue.record("synthetic frame failed")
            return
        }
        try session.append(image, delay: 0.1)
        try session.append(image, delay: 0.2)
        #expect(session.frameCount == 2)
        try session.finish()
        let decoded = try GIFDecoder.decode(url: url)
        #expect(decoded.frames.count == 2)
        #expect(abs(decoded.duration - 0.3) < 0.05)
        #expect(decoded.loopCount == 0)
    }

    @Test func gifCancelReleasesPartialFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-gif-\(UUID().uuidString).gif")
        let session = try GIFEncodeSession(url: url)
        session.cancel()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func retimerMapsPresentationTimePreservingDuration() {
        guard
            let buffer = TestAudioBuffers.pcm(
                frames: 1024, rate: 48_000, channels: 2,
                pts: CMTime(value: 0, timescale: 48_000), value: 0.1)
        else {
            Issue.record("synthetic audio failed")
            return
        }
        let target = CMTime(seconds: 9.5, preferredTimescale: 600)
        guard let retimed = AudioRetimer.retime(buffer, to: target) else {
            Issue.record("retime failed")
            return
        }
        #expect(abs(CMSampleBufferGetPresentationTimeStamp(retimed).seconds - 9.5) < 0.001)
        #expect(
            abs(CMSampleBufferGetDuration(retimed).seconds - CMSampleBufferGetDuration(buffer).seconds)
                < 0.0001)
    }

    @Test func levelMeterReadsSyntheticPCM() {
        guard
            let buffer = TestAudioBuffers.pcm(
                frames: 1024, rate: 48_000, channels: 2,
                pts: CMTime(value: 0, timescale: 48_000), value: 0.5)
        else {
            Issue.record("synthetic audio failed")
            return
        }
        let peak = AudioLevelMeter.peak(of: buffer)
        #expect(peak != nil)
        #expect(abs((peak ?? 0) - 0.5) < 0.01)
    }
}

/// ADR-0008 size envelope: fixed 30-frame 720p clips (text, motion,
/// animation) at each slider endpoint stay within budget, keep the
/// mapped frame counts, and decode with preserved timing.
@Suite struct GIFEnvelopeTests {
    @Test func fixedClipsMeetSizeEnvelope() throws {
        #expect(GIFQualityMap.map(0) == GIFQualityMap(scale: 0.25, frameInterval: 6))
        #expect(GIFQualityMap.map(1) == GIFQualityMap(scale: 1, frameInterval: 1))
        let text = try (0..<30).map { _ in try textFrame() }
        let motion = try (0..<30).map { try motionFrame(phase: $0) }
        let anim = try (0..<30).map { try animFrame(phase: $0) }
        for slider in [0.0, 0.7, 1.0] {
            let expectedKept = 30 / GIFQualityMap.map(slider).frameInterval
            try checkClip(frames: text, slider: slider, budget: 16 * 1024, expectedKept: expectedKept)
            try checkClip(frames: motion, slider: slider, budget: 128 * 1024, expectedKept: expectedKept)
            try checkClip(frames: anim, slider: slider, budget: 256 * 1024, expectedKept: expectedKept)
        }
    }

    private func checkClip(frames: [CGImage], slider: Double, budget: Int, expectedKept: Int) throws {
        let map = GIFQualityMap.map(slider)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-gif-envelope-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let session = try GIFEncodeSession(url: url, loopCount: 0)
        var index = 0
        for frame in frames {
            index += 1
            guard index % map.frameInterval == 0 else {
                continue
            }
            try session.append(
                GIFEncoder.scaled(frame, scale: map.scale) ?? frame,
                delay: 1.0 / 30.0 * Double(map.frameInterval))
        }
        try session.finish()
        let bytes = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        #expect(bytes <= budget, "slider \(slider): \(bytes) bytes over \(budget)")
        let decoded = try GIFDecoder.decode(url: url)
        #expect(decoded.frames.count == expectedKept)
        #expect(abs(decoded.duration - Double(expectedKept) / 30 * Double(map.frameInterval)) < 0.1)
    }

    private func makeContext() -> CGContext? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(
            data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func textFrame() throws -> CGImage {
        let context = try #require(makeContext())
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        var rowY = 10
        while rowY < 710 {
            context.fill(CGRect(x: 10, y: rowY, width: 1260, height: 4))
            rowY += 12
        }
        return try #require(context.makeImage())
    }

    private func motionFrame(phase: Int) throws -> CGImage {
        let context = try #require(makeContext())
        for row in 0..<720 {
            let level = CGFloat(row) / 720
            context.setFillColor(CGColor(srgbRed: level, green: 0.5, blue: 1 - level, alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: 1280, height: 1))
        }
        context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: (phase * 37) % 1220, y: 240, width: 60, height: 240))
        return try #require(context.makeImage())
    }

    private func animFrame(phase: Int) throws -> CGImage {
        let context = try #require(makeContext())
        let palette: [[CGFloat]] = [[0.2, 0.4, 1], [1, 0.8, 0.2], [0.3, 0.9, 0.4]]
        let fill = palette[phase % 3]
        context.setFillColor(CGColor(srgbRed: fill[0], green: fill[1], blue: fill[2], alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: (phase * 53) % 1040, y: (phase * 29) % 480, width: 240, height: 240))
        return try #require(context.makeImage())
    }
}
