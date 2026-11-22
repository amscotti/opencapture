import AppKit
import Foundation
import TestSupport
import Testing

@testable import OCPlatform

@Suite struct PlatformTests {
    @Test func pathsCreateManagedLayout() throws {
        let root = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(root) }
        let paths = OCPaths(root: root.appendingPathComponent("OpenCapture", isDirectory: true))
        try paths.ensureDirectories()
        for directory in paths.allManaged {
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
            #expect(isDirectory.boolValue)
        }
        #expect(paths.temp.lastPathComponent == "Temp")
        // Idempotent: second creation succeeds.
        try paths.ensureDirectories()
    }

    @Test func displaySnapshotExposesGeometryFrame() {
        let snapshot = DisplaySnapshot(
            displayID: 7,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            scale: 2,
            isMain: true
        )
        let frame = snapshot.geometryFrame
        #expect(frame.displayID == 7)
        #expect(frame.framePixels == CGRect(x: 0, y: 0, width: 3024, height: 1964))
    }

    @Test func makeSnapshotsMarksFirstDisplayAsMainAndPreservesInsets() {
        let raw: [NSScreenDisplayProvider.RawScreen] = [
            .init(
                displayID: 11,
                frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
                scale: 2,
                safeAreaTopPoints: 37
            ),
            .init(
                displayID: 22,
                frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
                scale: 1,
                safeAreaTopPoints: 0
            ),
            .init(
                displayID: nil,
                frame: CGRect(x: -800, y: 0, width: 800, height: 600),
                visibleFrame: CGRect(x: -800, y: 0, width: 800, height: 600),
                scale: 1,
                safeAreaTopPoints: 0
            ),
        ]
        let snapshots = NSScreenDisplayProvider.makeSnapshots(from: raw)
        #expect(snapshots.count == 3)
        #expect(snapshots[0].displayID == 11 && snapshots[0].isMain && snapshots[0].safeAreaTopPoints == 37)
        #expect(snapshots[0].visibleFrame == CGRect(x: 0, y: 0, width: 1512, height: 945))
        #expect(snapshots[1].displayID == 22 && !snapshots[1].isMain && snapshots[1].scale == 1)
        #expect(snapshots[2].displayID == 0 && !snapshots[2].isMain)
    }

    @Test func liveProviderMatchesSystemScreens() {
        let provider = NSScreenDisplayProvider()
        let snapshots = provider.currentSnapshots()
        // Headless runners may report zero screens; the adapter must mirror
        // the system exactly either way, never invent or drop entries.
        #expect(snapshots.count == NSScreen.screens.count)
        let ids = snapshots.map { $0.displayID }
        #expect(Set(ids).count == ids.count)
    }
}
