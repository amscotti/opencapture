import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import OCPlatform

// Serialized: both tests clear and read the shared general
// pasteboard, so parallel execution interleaves and flakes.
@Suite(.serialized) struct ClipboardServiceTests {
    @Test func copyImagePublishesPNGRepresentation() {
        // 1x1 PNG fixture, drawn header + minimal IDAT (decoding is the
        // pasteboard's job; the test pins that our bytes are published).
        let service = ClipboardService()
        let png = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        ])
        _ = service.copyImage(pngData: png)
        let published = NSPasteboard.general.data(forType: .png)
        #expect(published == png)
    }

    @Test func copyImagePublishesOneItemWithBothRepresentations() {
        let service = ClipboardService()
        let png = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        ])
        let tiff = Data([0x49, 0x49, 0x2A, 0x00])
        _ = service.copyImage(pngData: png, tiffData: tiff)
        let items = NSPasteboard.general.pasteboardItems ?? []
        #expect(items.count == 1)
        #expect(items.first?.data(forType: .png) == png)
        #expect(items.first?.data(forType: .tiff) == tiff)
    }

    @Test func copyFilePublishesFileURL() {
        let service = ClipboardService()
        let url = URL(fileURLWithPath: "/tmp/OpenCapture-clipboard-probe.png")
        _ = service.copyFile(url: url)
        let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(urls?.first == url)
    }
}

@Suite struct FinderServiceTests {
    @Test func trashMovesFileAside() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("trash-me.txt")
        try Data("x".utf8).write(to: file)
        let trashed = FinderService().trash([file])
        #expect(trashed == [file])
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

private final class SoundPlayRecorder: @unchecked Sendable {
    var played: [String] = []
}

@Suite struct SoundServiceTests {
    @Test func resolvesInCandidateOrderOrNilWhenMissing() {
        let live = SoundService().resolveSoundName()
        #expect(live == nil || SoundService.candidates.contains(live ?? ""))

        let fallback = SoundService(hasSound: { $0 == "Pop" }, playNamed: { _ in true })
        #expect(fallback.resolveSoundName() == "Pop")

        let preferred = SoundService(hasSound: { $0 == "Grab" || $0 == "Tink" }, playNamed: { _ in true })
        #expect(preferred.resolveSoundName() == "Grab")

        let none = SoundService(hasSound: { _ in false }, playNamed: { _ in true })
        #expect(none.resolveSoundName() == nil)
    }

    @Test func playCaptureAndTickPlayExpectedSoundsOnceOrNoOp() {
        let recorder = SoundPlayRecorder()
        let bothAvailable = SoundService(
            hasSound: { $0 == "Grab" || $0 == "Tink" },
            playNamed: {
                recorder.played.append($0)
                return true
            }
        )
        bothAvailable.playCaptureSound()
        bothAvailable.playTickSound()
        #expect(recorder.played == ["Grab", "Tink"])

        let popOnly = SoundService(
            hasSound: { $0 == "Pop" },
            playNamed: {
                recorder.played.append($0)
                return true
            }
        )
        popOnly.playTickSound()
        #expect(recorder.played == ["Grab", "Tink", "Pop"])

        let silent = SoundService(
            hasSound: { _ in false },
            playNamed: {
                recorder.played.append($0)
                return true
            }
        )
        silent.playCaptureSound()
        silent.playTickSound()
        #expect(recorder.played.count == 3)
    }
}

@Suite struct DisplaySnapshotQuartzTests {
    @Test func quartzFrameFlipsAboutMainHeight() {
        let snapshot = DisplaySnapshot(
            displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2, isMain: true)
        let quartz = snapshot.quartzFrame(mainHeightPoints: 982)
        #expect(quartz.framePoints == CGRect(x: 0, y: 0, width: 1512, height: 982))
        let lower = DisplaySnapshot(
            displayID: 2, frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080), scale: 1, isMain: false)
        #expect(lower.quartzFrame(mainHeightPoints: 982).framePoints == CGRect(x: 0, y: 982, width: 1920, height: 1080))
    }
}
