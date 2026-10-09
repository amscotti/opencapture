import CoreGraphics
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
}
