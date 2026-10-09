import AppKit
import Foundation
import OCPlatform
import TestSupport
import Testing

private struct StubDisplayProvider: DisplayProvider {
    let snapshots: [DisplaySnapshot]
    func currentSnapshots() -> [DisplaySnapshot] { snapshots }
}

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

    @Test func stubProviderSuppliesSnapshots() {
        let snapshots = [
            DisplaySnapshot(displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2, isMain: true),
            DisplaySnapshot(
                displayID: 2, frame: CGRect(x: 100, y: 0, width: 100, height: 100), scale: 1, isMain: false),
        ]
        let provider = StubDisplayProvider(snapshots: snapshots)
        #expect(provider.currentSnapshots() == snapshots)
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
