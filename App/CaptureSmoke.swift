#if DEBUG
    import AppKit
    import Foundation
    import OCCapture
    import OCCore
    import OCExport
    import OCPlatform

    /// Debug-only capture smoke harness (integration path): permission
    /// preflight, one fullscreen capture per display through the real
    /// capture service, pixel/dimension validation, and a machine-readable
    /// result file. No sockets, no URL scheme, no overlay UI. Triggered by
    /// the `--capture-smoke <result-dir>` launch argument.
    enum CaptureSmoke {
        static let argument = "--capture-smoke"

        struct DisplayRecord: Codable {
            let displayID: UInt32
            let expectedWidth: Int
            let expectedHeight: Int
            let actualWidth: Int
            let actualHeight: Int
            let bytes: Int
            let match: Bool
            let file: String?
        }

        struct Result: Codable {
            let status: String
            let reason: String?
            let permission: String
            let displays: [DisplayRecord]
        }

        /// Runs the harness and returns the process exit code: 0 pass, 1
        /// validation failure, 2 blocked (no permission / no displays).
        static func run(resultDir: URL) async -> Int32 {
            try? FileManager.default.createDirectory(at: resultDir, withIntermediateDirectories: true)
            let backend = SystemPermissionBackend()
            var permission = backend.query(.screenRecording)
            if permission == .requestNeeded,
                ProcessInfo.processInfo.environment["OC_REQUEST_CAPTURE_PERMISSION"] == "1"
            {
                permission = await backend.request(.screenRecording)
            }
            guard permission == .granted else {
                write(blockedResult(reason: "screen recording not granted", permission: permission), to: resultDir)
                return 2
            }
            let snapshots = NSScreenDisplayProvider().currentSnapshots()
            guard snapshots.first(where: { $0.isMain }) ?? snapshots.first != nil else {
                write(blockedResult(reason: "no displays", permission: permission), to: resultDir)
                return 2
            }
            let service = CaptureService(gateway: LiveSCKGateway())
            do {
                _ = try await service.shareableContent()
            } catch {
                write(
                    Result(
                        status: "error", reason: "shareable content failed: \(String(describing: error))",
                        permission: permission.rawValue, displays: []),
                    to: resultDir)
                return 1
            }
            let records = await captureAll(
                snapshots: snapshots, service: service, resultDir: resultDir)
            let failed = records.contains { !$0.match }
            write(
                Result(
                    status: failed ? "failed" : "passed", reason: nil,
                    permission: permission.rawValue, displays: records),
                to: resultDir)
            return failed ? 1 : 0
        }

        private static func blockedResult(reason: String, permission: PermissionStatus) -> Result {
            Result(status: "blocked", reason: reason, permission: permission.rawValue, displays: [])
        }

        private static func captureAll(
            snapshots: [DisplaySnapshot], service: CaptureService, resultDir: URL
        ) async -> [DisplayRecord] {
            guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
                return []
            }
            var records: [DisplayRecord] = []
            for snapshot in snapshots {
                records.append(
                    await captureOne(
                        snapshot: snapshot, mainHeight: main.frame.height,
                        service: service, resultDir: resultDir))
            }
            return records
        }

        private static func captureOne(
            snapshot: DisplaySnapshot, mainHeight: CGFloat, service: CaptureService, resultDir: URL
        ) async -> DisplayRecord {
            let frame = snapshot.quartzFrame(mainHeightPoints: mainHeight)
            // Expect true physical pixels, computed independently of the
            // gateway: snapshot points × backing scale. A capture at point
            // resolution (the historic Retina defect) fails this check.
            let expectedWidth = Int((snapshot.frame.width * snapshot.scale).rounded())
            let expectedHeight = Int((snapshot.frame.height * snapshot.scale).rounded())
            do {
                let request = DisplayCaptureRequest(
                    display: frame, excludingWindowIDs: [],
                    notchStripPoints: 0, cropNotch: false, options: CaptureOptions())
                let result = try await service.captureDisplay(request)
                let encoded = try ImageEncoder.encode(result.image, format: .png, quality: 1)
                let name = "display-\(snapshot.displayID).png"
                try encoded.data.write(to: resultDir.appendingPathComponent(name))
                return DisplayRecord(
                    displayID: snapshot.displayID,
                    expectedWidth: expectedWidth,
                    expectedHeight: expectedHeight,
                    actualWidth: result.image.width,
                    actualHeight: result.image.height,
                    bytes: encoded.byteCount,
                    match: isMatch(
                        expectedWidth: expectedWidth, expectedHeight: expectedHeight,
                        imageWidth: result.image.width, imageHeight: result.image.height),
                    file: name)
            } catch {
                return DisplayRecord(
                    displayID: snapshot.displayID,
                    expectedWidth: expectedWidth,
                    expectedHeight: expectedHeight,
                    actualWidth: 0, actualHeight: 0, bytes: 0, match: false, file: nil)
            }
        }

        private static func isMatch(expectedWidth: Int, expectedHeight: Int, imageWidth: Int, imageHeight: Int) -> Bool
        {
            expectedWidth == imageWidth && expectedHeight == imageHeight
                && imageWidth > 0 && imageHeight > 0
        }

        private static func write(_ result: Result, to dir: URL) {
            let url = dir.appendingPathComponent("result.json")
            if let data = try? JSONEncoder().encode(result) {
                try? data.write(to: url)
            }
        }
    }
#endif
