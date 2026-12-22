import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport
import OCSettings
import TestSupport
import Testing

@Suite struct ImageEncoderTests {
    @Test func pngRoundTripPreservesPixels() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let encoded = try ImageEncoder.encode(card, format: .png, quality: 1)
        #expect(encoded.format == .png)
        #expect(encoded.byteCount > 0)
        let decoded = try #require(ImageEncoder.decode(encoded))
        #expect(decoded.width == 64)
        #expect(decoded.height == 64)
        let pixel = try #require(SyntheticCaptureImage.pixel(decoded, pointX: 4, pointY: 4))
        #expect(pixel.red == 255)
        #expect(pixel.green == 0)
        #expect(pixel.blue == 0)
    }

    @Test func jpegFlattensAlphaOverWhite() throws {
        let clear = try #require(
            SyntheticCaptureImage.solid(width: 16, height: 16, red: 1, green: 0, blue: 0, alpha: 0))
        let encoded = try ImageEncoder.encode(clear, format: .jpeg, quality: 0.9)
        let decoded = try #require(ImageEncoder.decode(encoded))
        #expect(decoded.alphaInfo == .noneSkipLast || decoded.alphaInfo == .none)
        let pixel = try #require(SyntheticCaptureImage.pixel(decoded, pointX: 4, pointY: 4))
        #expect(pixel.red > 200)
    }

    @Test func heicRoundTripsDimensions() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let encoded = try ImageEncoder.encode(card, format: .heic, quality: 0.9)
        let decoded = try #require(ImageEncoder.decode(encoded))
        #expect(decoded.width == 64)
        #expect(decoded.height == 64)
    }

    @Test func qualityChangesJpegSize() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 256, height: 256))
        let high = try ImageEncoder.encode(card, format: .jpeg, quality: 1)
        let low = try ImageEncoder.encode(card, format: .jpeg, quality: 0.1)
        #expect(high.byteCount != low.byteCount)
    }

    @Test func webPRefusesHonestly() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        #expect(throws: OCError(code: .encoderUnavailable, details: ["format": "webP"])) {
            try ImageEncoder.encode(card, format: .webP, quality: 1)
        }
    }

    @Test func encodedProfileSurvivesRoundTrip() throws {
        guard let p3Space = CGColorSpace(name: CGColorSpace.displayP3) else {
            Issue.record("Display-P3 color space unavailable")
            return
        }
        let card = try #require(SyntheticCaptureImage.quadrantCard(space: p3Space))
        let encoded = try ImageEncoder.encode(card, format: .png, quality: 1)
        let decoded = try #require(ImageEncoder.decode(encoded))
        #expect(OCColorPolicy.classify(decoded.colorSpace) == .displayP3)
    }

    @Test func jpegFlattensNonRGBGrayscaleOverWhite() throws {
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard
            let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else {
            Issue.record("Grayscale context unavailable")
            return
        }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let grayImage = try #require(context.makeImage())
        let encoded = try ImageEncoder.encode(grayImage, format: .jpeg, quality: 0.9)
        let decoded = try #require(ImageEncoder.decode(encoded))
        #expect(decoded.width == 16 && decoded.height == 16)
    }

    @Test func jpegFlattensRGBWithNilOrAlphaFallback() throws {
        // Construct a 1-channel grayscale+alpha image (non-RGB space with alpha)
        let graySpace = CGColorSpaceCreateDeviceGray()
        let bytes = [UInt8](repeating: 0, count: 16 * 16 * 2)
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let grayAlpha = try #require(
            CGImage(
                width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: 32,
                space: graySpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let encoded = try ImageEncoder.encode(grayAlpha, format: .jpeg, quality: 0.9)
        let decoded = try #require(ImageEncoder.decode(encoded))
        let pixel = try #require(SyntheticCaptureImage.pixel(decoded, pointX: 4, pointY: 4))
        #expect(pixel.red > 200 && pixel.green > 200 && pixel.blue > 200)
    }

    @Test func gifScalerHandlesNonRGBGrayscaleImage() throws {
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard
            let context = CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else {
            Issue.record("Grayscale context unavailable")
            return
        }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let grayImage = try #require(context.makeImage())
        let scaled = try #require(GIFEncoder.scaled(grayImage, scale: 0.5))
        #expect(scaled.width == 16 && scaled.height == 16)
    }
}

@Suite struct VideoEncoderAndTrimmerTests {
    @Test func hevcSettingsOmitH264ProfileLevel() {
        let hevc = MP4FileWriter.videoSettings(
            width: 1920, height: 1080, frameRate: .fps30, codec: .hevc)
        let hevcCompression = hevc[AVVideoCompressionPropertiesKey] as? [String: Any]
        #expect(hevc[AVVideoCodecKey] as? AVVideoCodecType == .hevc)
        #expect(hevcCompression?[AVVideoProfileLevelKey] == nil)

        let h264 = MP4FileWriter.videoSettings(
            width: 1920, height: 1080, frameRate: .fps30, codec: .h264)
        let h264Compression = h264[AVVideoCompressionPropertiesKey] as? [String: Any]
        #expect(h264[AVVideoCodecKey] as? AVVideoCodecType == .h264)
        #expect(h264Compression?[AVVideoProfileLevelKey] as? String == AVVideoProfileLevelH264HighAutoLevel)
    }

    @Test func hevcCapabilityProbeValidatesCleanly() async {
        await EncoderGate.run {
            let verdict = await VideoCapability.validate(
                width: 640, height: 480, frameRate: .fps30, codec: .hevc)
            #expect(verdict.supported, "HEVC capability validation failed: \(verdict.reason ?? "unknown")")
        }
    }

    @Test func trimMovieExportsAndHonorsCancellation() async throws {
        try await EncoderGate.run {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("MediaTrimmerTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }

            let source = root.appendingPathComponent("source.mp4")
            let writer = MP4FileWriter()
            try writer.start(url: source, width: 64, height: 64, frameRate: .fps30, codec: .h264)
            for frameIndex in 0..<15 {
                let buffer = try #require(makeSolidBuffer(width: 64, height: 64))
                writer.append(buffer, at: CMTime(value: Int64(frameIndex * 20), timescale: 600))
            }
            _ = try await writer.finish()

            let trimmed = root.appendingPathComponent("trimmed.mp4")
            try await MediaTrimmer.trimMovie(source: source, destination: trimmed, start: 0, end: 0.3)
            #expect(FileManager.default.fileExists(atPath: trimmed.path))

            let cancelledDest = root.appendingPathComponent("cancelled.mp4")
            do {
                try await MediaTrimmer.trimMovie(
                    source: source, destination: cancelledDest, start: 0, end: 0.3,
                    isCancelled: { true })
                Issue.record("expected recordingCancelled")
            } catch let error as OCError {
                #expect(error.code == .recordingCancelled)
            }
            #expect(!FileManager.default.fileExists(atPath: cancelledDest.path))
        }
    }

    private func makeSolidBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard status == kCVReturnSuccess else { return nil }
        return buffer
    }
}

@Suite struct ExportDestinationTests {
    @Test func filenameAddsSuffixAndExtension() {
        #expect(ExportDestination.filename(stem: "Shot", format: .png, retinaSuffix: true) == "Shot@2x.png")
        #expect(ExportDestination.filename(stem: "Shot", format: .jpeg, retinaSuffix: false) == "Shot.jpg")
        #expect(ExportDestination.filename(stem: "a/b", format: .png, retinaSuffix: false) == "a-b.png")
    }

    @Test func subfoldersMapKinds() {
        #expect(ExportDestination.subfolder(kind: .area, enabled: true) == "Areas")
        #expect(ExportDestination.subfolder(kind: .window, enabled: true) == "Windows")
        #expect(ExportDestination.subfolder(kind: .display, enabled: true) == "Displays")
        #expect(ExportDestination.subfolder(kind: .area, enabled: false) == nil)
    }

    @Test func uniqueURLSkipsCollisions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("x".utf8).write(to: folder.appendingPathComponent("Shot.png"))
        let unique = ExportDestination.uniqueURL(in: folder, filename: "Shot.png")
        #expect(unique.lastPathComponent == "Shot 2.png")
        let free = ExportDestination.uniqueURL(in: folder, filename: "Other.png")
        #expect(free.lastPathComponent == "Other.png")
    }
}

@Suite struct ExportPipelineTests {
    @Test func restagingPreservesThePreparedFormatAndBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp")))
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let encoded = try ImageEncoder.encode(image, format: .jpeg, quality: 0.35)
        let prepared = try await pipeline.stageImage(encoded: encoded, filename: "Retained.jpg")
        let destination = root.appendingPathComponent("Retained.jpg")
        try await pipeline.commit(prepared, to: destination)
        #expect(prepared.encoded.format == .jpeg, "IO-01/02: restaging must not use new preference defaults")
        #expect(try Data(contentsOf: destination) == encoded.data)
    }

    @Test func prepareCommitRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp")))
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let prepared = try await pipeline.prepareFile(
            image: card, filename: "Shot.png", format: .png, quality: 1)
        #expect(prepared.pixelSize == CGSize(width: 64, height: 64))
        let destination = root.appendingPathComponent("Shot.png")
        try await pipeline.commit(prepared, to: destination)
        #expect(FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func discardReleasesLease() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = JournaledFileStore(root: root.appendingPathComponent("temp"))
        let pipeline = ExportPipeline(files: store)
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let prepared = try await pipeline.prepareFile(
            image: card, filename: "Shot.png", format: .png, quality: 1)
        await pipeline.discard(prepared)
        #expect(await store.activeLeases().isEmpty)
    }

    @Test func prepareMovieFileStagesBytesWithoutLoadingThem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp")))
        let source = root.appendingPathComponent("clip.mp4")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("movie-bytes".utf8).write(to: source)
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let poster = try ImageEncoder.encode(card, format: .png, quality: 1)
        let prepared = try await pipeline.prepareMovieFile(
            sourceURL: source, filename: "Clip.mp4", poster: poster)
        #expect(prepared.filename == "Clip.mp4")
        #expect(prepared.pixelSize == CGSize(width: 64, height: 64))
        let staged = try #require(prepared.staged)
        #expect(try Data(contentsOf: staged.fileURL) == Data("movie-bytes".utf8))
        let destination = root.appendingPathComponent("Clip.mp4")
        try await pipeline.commit(prepared, to: destination)
        #expect(try Data(contentsOf: destination) == Data("movie-bytes".utf8))
    }

    @Test func mp4FileWriterPlacesMoovBeforeMdat() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outputURL = root.appendingPathComponent("faststart.mp4")
        let writer = MP4FileWriter()
        try writer.start(url: outputURL, width: 128, height: 128, frameRate: .fps30, codec: .h264)
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, 128, 128, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pixelBuffer)
        for frame in 0..<5 {
            let pts = CMTime(value: CMTimeValue(frame), timescale: 30)
            #expect(writer.append(buffer, at: pts))
        }
        _ = try await writer.finish()
        let atoms = try topLevelMP4Atoms(url: outputURL)
        let moov = try #require(atoms["moov"])
        let mdat = try #require(atoms["mdat"])
        #expect(moov < mdat)
    }

    private func topLevelMP4Atoms(url: URL) throws -> [String: UInt64] {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var offsets: [String: UInt64] = [:]
        var cursor = 0
        while cursor + 8 <= data.count {
            let rawSize =
                (UInt64(data[cursor]) << 24) | (UInt64(data[cursor + 1]) << 16)
                | (UInt64(data[cursor + 2]) << 8) | UInt64(data[cursor + 3])
            let name = String(bytes: data[(cursor + 4)..<(cursor + 8)], encoding: .ascii) ?? ""
            if offsets[name] == nil {
                offsets[name] = UInt64(cursor)
            }
            let atomSize: UInt64
            if rawSize == 1, cursor + 16 <= data.count {
                var extended: UInt64 = 0
                for byteIndex in 0..<8 {
                    extended = (extended << 8) | UInt64(data[cursor + 8 + byteIndex])
                }
                atomSize = extended
            } else if rawSize == 0 {
                break
            } else {
                atomSize = rawSize
            }
            guard atomSize >= 8 else { break }
            cursor += Int(atomSize)
        }
        return offsets
    }
}
