#if DEBUG
    import AppKit
    import Foundation
    import OCCore
    import OCPlatform
    import OCRecording

    /// Debug-only recording smoke harness (integration path): records 5
    /// seconds of the main display through the real recording service
    /// (live ScreenCaptureKit source, real writers, staged finalize,
    /// flattened export), then verifies the file exists, plays, and has
    /// the expected duration. Silent display-only recording: no mic,
    /// camera, or input monitoring involved. Triggered by the
    /// `--record-smoke <result-dir>` launch argument.
    enum RecordSmoke {
        static let argument = "--record-smoke"
        /// Recorded wall time in seconds.
        static let recordSeconds = 5
        /// Plausible flattened duration bounds (stop latency and loaded
        /// machines add slack; zero-length or doubled output fails).
        static let minDuration = 4.0
        static let maxDuration = 7.0

        struct Result: Codable {
            let status: String
            let reason: String?
            let permission: String
            let durationSeconds: Double?
            let pixelWidth: Int?
            let pixelHeight: Int?
            let byteCount: Int?
            let file: String?
        }

        /// Runs the harness and returns the process exit code: 0 pass, 1
        /// failure, 2 blocked (no permission / no displays).
        static func run(resultDir: URL) async -> Int32 {
            try? FileManager.default.createDirectory(at: resultDir, withIntermediateDirectories: true)
            if let pid = try? JSONEncoder().encode(ProcessInfo.processInfo.processIdentifier) {
                try? pid.write(to: resultDir.appendingPathComponent("pid.json"), options: .atomic)
            }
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
            guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
                write(blockedResult(reason: "no displays", permission: permission), to: resultDir)
                return 2
            }
            do {
                let finished = try await recordMainDisplay(main: main, snapshots: snapshots, resultDir: resultDir)
                return await verify(finished: finished, resultDir: resultDir, permission: permission)
            } catch let error as OCError {
                write(
                    Result(
                        status: "error", reason: "recording failed: \(error.code)",
                        permission: permission.rawValue, durationSeconds: nil,
                        pixelWidth: nil, pixelHeight: nil, byteCount: nil, file: nil),
                    to: resultDir)
                return 1
            } catch {
                write(
                    Result(
                        status: "error", reason: "recording failed: \(String(describing: error))",
                        permission: permission.rawValue, durationSeconds: nil,
                        pixelWidth: nil, pixelHeight: nil, byteCount: nil, file: nil),
                    to: resultDir)
                return 1
            }
        }

        private static func blockedResult(reason: String, permission: PermissionStatus) -> Result {
            Result(
                status: "blocked", reason: reason, permission: permission.rawValue,
                durationSeconds: nil, pixelWidth: nil, pixelHeight: nil, byteCount: nil, file: nil)
        }

        private static func recordMainDisplay(
            main: DisplaySnapshot, snapshots: [DisplaySnapshot], resultDir: URL
        ) async throws -> FinishedRecording {
            let target = RecordingTarget.display(displayID: main.displayID)
            let config = RecordingConfig(target: target, preset: .balanced1080p30, systemAudio: false)
            let geometry = RecordingRunBuilder.geometry(
                target: target, windowFrameQuartz: nil,
                snapshots: snapshots, mainHeightPoints: main.frame.height)
            guard
                let request = RecordingRunBuilder.streamRequest(
                    target: target, preset: config.preset, windowFrameQuartz: nil,
                    environment: StreamRequestEnvironment(
                        snapshots: snapshots, mainHeightPoints: main.frame.height,
                        capturesAudio: false, excludingWindowIDs: []))
            else {
                throw OCError(code: .recordingTargetGone)
            }
            let screen = LiveScreenRecorder(request: request)
            let service = RecordingService(
                config: config, geometry: geometry, countdownSeconds: 0,
                screen: screen, systemAudio: nil,
                stagingRoot: resultDir.appendingPathComponent("staging", isDirectory: true),
                retainedRoot: resultDir.appendingPathComponent("retained", isDirectory: true))
            try await service.start()
            try? await Task.sleep(for: .seconds(recordSeconds))
            return try await service.stop()
        }

        /// Verifies the flattened file: exists, copies it into the
        /// result dir, then independently re-probes the copy for
        /// playability, duration, and size.
        private static func verify(
            finished: FinishedRecording, resultDir: URL, permission: PermissionStatus
        ) async -> Int32 {
            let staged = finished.flattenedStagedURL
            guard FileManager.default.fileExists(atPath: staged.path) else {
                write(
                    Result(
                        status: "failed", reason: "flattened file missing",
                        permission: permission.rawValue, durationSeconds: nil,
                        pixelWidth: nil, pixelHeight: nil, byteCount: nil, file: nil),
                    to: resultDir)
                return 1
            }
            let name = "record-smoke.mp4"
            let destination = resultDir.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.copyItem(at: staged, to: destination)
            } catch {
                write(
                    Result(
                        status: "failed", reason: "evidence copy failed",
                        permission: permission.rawValue, durationSeconds: nil,
                        pixelWidth: nil, pixelHeight: nil, byteCount: nil, file: nil),
                    to: resultDir)
                return 1
            }
            guard let info = try? await MovieProbe.probe(url: destination) else {
                write(
                    Result(
                        status: "failed", reason: "flattened copy unplayable",
                        permission: permission.rawValue, durationSeconds: nil,
                        pixelWidth: nil, pixelHeight: nil,
                        byteCount: finished.info.byteCount, file: name),
                    to: resultDir)
                return 1
            }
            let durationOK = info.durationSeconds >= minDuration && info.durationSeconds <= maxDuration
            let sizeOK = info.pixelWidth > 0 && info.pixelHeight > 0
            let passed = durationOK && sizeOK
            write(
                Result(
                    status: passed ? "passed" : "failed",
                    reason: passed
                        ? nil
                        : "duration \(info.durationSeconds)s size \(info.pixelWidth)x\(info.pixelHeight)",
                    permission: permission.rawValue, durationSeconds: info.durationSeconds,
                    pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight,
                    byteCount: info.byteCount, file: name),
                to: resultDir)
            return passed ? 0 : 1
        }

        private static func write(_ result: Result, to dir: URL) {
            let url = dir.appendingPathComponent("result.json")
            if let data = try? JSONEncoder().encode(result) {
                try? data.write(to: url)
            }
        }
    }
#endif
