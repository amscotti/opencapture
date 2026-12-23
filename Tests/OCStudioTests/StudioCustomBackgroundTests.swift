import CoreGraphics
import Foundation
import OCBackground
import OCCore
import OCExport
import OCRecording
import TestSupport
import Testing

@testable import OCStudio

@Suite struct StudioCustomBackgroundTests {
    private static func makeMinimalProject(at packageURL: URL) throws -> StudioProjectDocument {
        let sources = packageURL.appendingPathComponent(StudioPackageLayout.sourcesDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data([0]).write(to: sources.appendingPathComponent("screen.mp4"))
        let document = StudioProjectDocument(
            source: StudioSource(
                kind: .flatImport,
                files: StudioSourceFiles(screen: "screen.mp4", journal: nil),
                width: 64, height: 48, duration: 2, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 2)])
        _ = try StudioStore.save(document: document, packageURL: packageURL, appVersion: "0.0-test")
        return document
    }

    @Test func saveWithoutCustomBackgroundDoesNotCreateAssetsDir() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let package = directory.appendingPathComponent("plain.ocproj", isDirectory: true)
        _ = try Self.makeMinimalProject(at: package)
        let assetsURL = package.appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: assetsURL.path))
    }

    @Test func customBackgroundSaveReopenRenderAndOrphanGC() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let package = directory.appendingPathComponent("custom-bg.ocproj", isDirectory: true)
        var document = try Self.makeMinimalProject(at: package)
        let background = try #require(SyntheticCaptureImage.solid(width: 48, height: 48, red: 0, green: 0, blue: 1))
        let bgPNG = try GuardedImageLoader.normalizeToPNG(background)
        let assetName = "assets/bg-one.png"
        document.background.style = BackgroundStyle(
            fill: .customImage(assetName: assetName), padding: 16, shadowRadius: 0)
        _ = try StudioStore.save(
            document: document, packageURL: package, appVersion: "0.0-test",
            pendingAssets: [assetName: bgPNG])

        let reopened = try StudioStore.open(packageURL: package)
        let loadedAssets = try reopened.loadBackgroundAssets()
        #expect(loadedAssets[assetName] != nil)
        let foreground = try #require(SyntheticCaptureImage.solid(width: 32, height: 24, red: 1, green: 0, blue: 0))
        let inputs = StudioFrameInputs(
            document: reopened.document,
            timelineTime: 0,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in foreground },
            backgroundAssets: loadedAssets)
        let rendered = try #require(StudioRenderGraph.composeSingle(inputs: inputs, sourceTime: 0, timelineTime: 0))
        let corner = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 2, pointY: 2))
        #expect(corner.blue > 200 && corner.red < 40)

        // Switching off custom image removes assets/ on save (orphan GC).
        var cleared = reopened.document
        cleared.background.style = nil
        _ = try StudioStore.save(document: cleared, packageURL: package, appVersion: "0.0-test")
        let assetsURL = package.appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: assetsURL.path))
    }

    @Test func missingOrEscapingBackgroundAssetFailsOpen() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let package = directory.appendingPathComponent("bad-bg.ocproj", isDirectory: true)
        var document = try Self.makeMinimalProject(at: package)
        let background = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 1, green: 0, blue: 0))
        let bgPNG = try GuardedImageLoader.normalizeToPNG(background)
        document.background.style = BackgroundStyle(
            fill: .customImage(assetName: "assets/bg.png"), padding: 8, shadowRadius: 0)
        _ = try StudioStore.save(
            document: document, packageURL: package, appVersion: "0.0-test",
            pendingAssets: ["assets/bg.png": bgPNG])

        let assetURL = package.appendingPathComponent("assets/bg.png", isDirectory: false)
        try FileManager.default.removeItem(at: assetURL)
        do {
            _ = try StudioStore.open(packageURL: package)
            Issue.record("expected missing background asset failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "background-asset-missing")
        }

        let outside = directory.appendingPathComponent("outside.png", isDirectory: false)
        try bgPNG.write(to: outside)
        try FileManager.default.createSymbolicLink(at: assetURL, withDestinationURL: outside)
        do {
            _ = try StudioStore.open(packageURL: package)
            Issue.record("expected asset-escape failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "asset-escape")
        }
    }

    @Test func backgroundLayerCacheKeysOnAssetIdentity() throws {
        let cache = BackgroundLayerCache(observeMemoryPressure: false)
        let red = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 1, green: 0, blue: 0))
        let green = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 0, green: 1, blue: 0))
        let style = BackgroundStyle(fill: .customImage(assetName: "assets/same.png"), padding: 8, shadowRadius: 0)
        let first = try #require(
            cache.layer(contentWidth: 32, contentHeight: 24, style: style, assets: ["assets/same.png": red]))
        let second = try #require(
            cache.layer(contentWidth: 32, contentHeight: 24, style: style, assets: ["assets/same.png": green]))
        let firstPixel = try #require(SyntheticCaptureImage.pixel(first.staticCG, pointX: 2, pointY: 2))
        let secondPixel = try #require(SyntheticCaptureImage.pixel(second.staticCG, pointX: 2, pointY: 2))
        #expect(firstPixel.red > 200 && firstPixel.green < 40)
        #expect(secondPixel.green > 200 && secondPixel.red < 40)
    }

    @Test func commitStagedWriteRollsBackAssetsWhenManifestSwapFails() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let package = directory.appendingPathComponent("rollback.ocproj", isDirectory: true)
        var document = try Self.makeMinimalProject(at: package)
        let red = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 1, green: 0, blue: 0))
        let redPNG = try GuardedImageLoader.normalizeToPNG(red)
        let blue = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 0, green: 0, blue: 1))
        let bluePNG = try GuardedImageLoader.normalizeToPNG(blue)
        document.background.style = BackgroundStyle(
            fill: .customImage(assetName: "assets/old.png"), padding: 8, shadowRadius: 0)
        _ = try StudioStore.save(
            document: document, packageURL: package, appVersion: "0.0-test",
            pendingAssets: ["assets/old.png": redPNG])

        let manager = FileManager.default
        let staging = directory.appendingPathComponent("staging", isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        let stagedAssets = staging.appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
        let stagedManifest = staging.appendingPathComponent(ProjectPackageLayout.manifestFilename)
        try manager.createDirectory(at: stagedAssets, withIntermediateDirectories: true)
        try bluePNG.write(to: stagedAssets.appendingPathComponent("new.png"))
        try Data("new".utf8).write(to: stagedManifest)

        let injectedError = OCError(code: .projectCorrupt, details: ["reason": "injected"])
        // Case 1: replacing A -> B fails manifest swap -> A is restored and B is removed.
        #expect(throws: OCError.self) {
            try StudioStore.commitStagedWrite(
                packageURL: package,
                staging: staging,
                stagedAssetsURL: stagedAssets,
                stagedManifestURL: stagedManifest,
                hasAssets: true,
                swapManifest: { _, _ in throw injectedError })
        }
        let reopened = try StudioStore.open(packageURL: package)
        #expect(try reopened.loadBackgroundAssets()["assets/old.png"] != nil)
        #expect(!manager.fileExists(atPath: package.appendingPathComponent("assets/new.png").path))

        // Case 2: removing A -> none fails manifest swap -> A is restored.
        #expect(throws: OCError.self) {
            try StudioStore.commitStagedWrite(
                packageURL: package,
                staging: staging,
                stagedAssetsURL: stagedAssets,
                stagedManifestURL: stagedManifest,
                hasAssets: false,
                swapManifest: { _, _ in throw injectedError })
        }
        #expect(manager.fileExists(atPath: package.appendingPathComponent("assets/old.png").path))

        // Case 3: adding none -> B fails manifest swap -> no orphan assets/ remains.
        var cleared = reopened.document
        cleared.background.style = nil
        _ = try StudioStore.save(document: cleared, packageURL: package, appVersion: "0.0-test")
        let assetsDir = package.appendingPathComponent(StudioPackageLayout.assetsDirectory, isDirectory: true)
        #expect(!manager.fileExists(atPath: assetsDir.path))
        try manager.createDirectory(at: stagedAssets, withIntermediateDirectories: true)
        try bluePNG.write(to: stagedAssets.appendingPathComponent("new.png"))
        #expect(throws: OCError.self) {
            try StudioStore.commitStagedWrite(
                packageURL: package,
                staging: staging,
                stagedAssetsURL: stagedAssets,
                stagedManifestURL: stagedManifest,
                hasAssets: true,
                swapManifest: { _, _ in throw injectedError })
        }
        #expect(!manager.fileExists(atPath: assetsDir.path))
    }
}
