import Foundation
import OCCore

/// Staged finalization and next-launch reconciliation (crash safety).
/// Stop finalizes inside staging, verifies playability, then commits
/// atomically: the destination first receives a temp file in its own
/// directory, which is renamed over nothing (unique names only), so
/// final destinations contain only complete files and previous
/// exports are never modified in place.
public enum RecordingFinalizer {
    public struct FinalizeReport: Sendable, Equatable {
        public var playable: Bool
        public var issues: [String]

        public init(playable: Bool, issues: [String] = []) {
            self.playable = playable
            self.issues = issues
        }
    }

    /// Verifies one staged bundle: manifest parses, the journal
    /// parses, the screen track plays with the manifested duration,
    /// and every claimed audio/camera track plays.
    public static func verify(bundleURL: URL) async -> FinalizeReport {
        var issues: [String] = []
        let manifest: SourceBundleManifest
        do {
            manifest = try SourceBundleReader.loadManifest(bundleURL: bundleURL)
        } catch {
            return FinalizeReport(playable: false, issues: ["manifest"])
        }
        do {
            _ = try SourceBundleReader.loadJournal(bundleURL: bundleURL)
        } catch {
            issues.append("journal")
        }
        let statuses = SourceBundleReader.trackStatus(bundleURL: bundleURL, manifest: manifest)
        for status in statuses where !status.exists {
            issues.append("missing:\(status.name)")
        }
        if !issues.isEmpty {
            return FinalizeReport(playable: false, issues: issues)
        }
        issues += await screenIssues(bundleURL: bundleURL, manifest: manifest)
        issues += await systemIssues(bundleURL: bundleURL, manifest: manifest)
        issues += await micIssues(bundleURL: bundleURL, manifest: manifest)
        issues += await cameraIssues(bundleURL: bundleURL, manifest: manifest)
        return FinalizeReport(playable: issues.isEmpty, issues: issues)
    }

    private static func screenIssues(bundleURL: URL, manifest: SourceBundleManifest) async -> [String] {
        do {
            let info = try await MovieProbe.probe(
                url: bundleURL.appendingPathComponent(SourceBundleLayout.screenTrack))
            var found: [String] = []
            if info.durationSeconds <= 0 {
                found.append("screen-empty")
            }
            if info.pixelWidth != manifest.outputWidth || info.pixelHeight != manifest.outputHeight {
                found.append("screen-size-mismatch")
            }
            return found
        } catch {
            return ["screen-unplayable"]
        }
    }

    private static func systemIssues(bundleURL: URL, manifest: SourceBundleManifest) async -> [String] {
        guard manifest.hasSystemTrack else {
            return []
        }
        let url = bundleURL.appendingPathComponent(SourceBundleLayout.systemTrack)
        if let duration = try? await MovieProbe.probeAudio(url: url), duration <= 0 {
            return ["system-empty"]
        }
        if (try? await MovieProbe.probeAudio(url: url)) == nil {
            return ["system-unplayable"]
        }
        return []
    }

    private static func micIssues(bundleURL: URL, manifest: SourceBundleManifest) async -> [String] {
        guard manifest.hasMicTrack else {
            return []
        }
        var found: [String] = []
        let segments =
            manifest.micSegments.isEmpty
            ? [SourceBundleLayout.micTrack(segment: 0)] : manifest.micSegments
        for segment in segments {
            let duration = try? await MovieProbe.probeAudio(
                url: bundleURL.appendingPathComponent(segment))
            if duration == nil {
                found.append("mic-unplayable:\(segment)")
            }
        }
        return found
    }

    private static func cameraIssues(bundleURL: URL, manifest: SourceBundleManifest) async -> [String] {
        guard manifest.hasCameraTrack else {
            return []
        }
        let camera = try? await MovieProbe.probe(
            url: bundleURL.appendingPathComponent(SourceBundleLayout.cameraTrack))
        return camera == nil ? ["camera-unplayable"] : []
    }

    /// Commits one staged file to `destination` (a full file URL with
    /// a unique name). Copies to a temp sibling, verifies the byte
    /// count, then renames. The destination's previous content is
    /// never touched: names are unique per recording.
    public static func commitFile(staged: URL, destination: URL) async throws {
        let manager = FileManager.default
        let temp = destination.deletingLastPathComponent().appendingPathComponent(
            destination.lastPathComponent + ".tmp-\(UUID().uuidString)")
        do {
            if manager.fileExists(atPath: temp.path) {
                try manager.removeItem(at: temp)
            }
            try manager.copyItem(at: staged, to: temp)
            let stagedSize = (try? manager.attributesOfItem(atPath: staged.path)[.size] as? Int) ?? -1
            let tempSize = (try? manager.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? -2
            guard stagedSize >= 0, stagedSize == tempSize else {
                try? manager.removeItem(at: temp)
                throw OCError(code: .recordingFinalizeFailed, details: ["reason": "copy-verify"])
            }
            try manager.moveItem(at: temp, to: destination)
        } catch let ocError as OCError {
            try? manager.removeItem(at: temp)
            throw ocError
        } catch {
            try? manager.removeItem(at: temp)
            throw OCError(
                code: .recordingFinalizeFailed, recovery: .retry,
                details: ["reason": "commit", "underlying": String(describing: error)])
        }
    }

    /// Commits one staged bundle directory to `destination` (unique
    /// name). Same temp-plus-rename protocol as files.
    public static func commitBundle(staged: URL, destination: URL) async throws {
        let manager = FileManager.default
        let temp = destination.deletingLastPathComponent().appendingPathComponent(
            destination.lastPathComponent + ".tmp-\(UUID().uuidString)")
        do {
            if manager.fileExists(atPath: temp.path) {
                try manager.removeItem(atPath: temp.path)
            }
            try manager.copyItem(at: staged, to: temp)
            // Keep staged/in-progress.json intact for crash recovery until
            // cleanup removes staging, but strip it from the finalized copy.
            try? manager.removeItem(
                at: temp.appendingPathComponent(SourceBundleLayout.inProgressMarker))
            try manager.moveItem(at: temp, to: destination)
        } catch let ocError as OCError {
            try? manager.removeItem(at: temp)
            throw ocError
        } catch {
            try? manager.removeItem(at: temp)
            throw OCError(
                code: .recordingFinalizeFailed, recovery: .retry,
                details: ["reason": "bundle-commit", "underlying": String(describing: error)])
        }
    }
}

/// Next-launch reconciliation over the staging root. Nothing here
/// promises stop-time cleanup during SIGKILL: the recovery runs here,
/// at the next launch, and dispositions every leftover explicitly.
public enum RecordingReconciler {
    public enum Disposition: Sendable, Equatable {
        /// Complete and verified: moved to `recovered/` for the user.
        case recovered(name: String)
        /// Incomplete but resumable stages (journal/manifest only).
        case quarantined(name: String, reason: String)
        /// Nothing salvageable: removed after reporting.
        case discarded(name: String, reason: String)
        /// Bytes remain in staging because recovery publication failed.
        case deferred(name: String, reason: String)
    }

    /// Scans `stagingRoot` for leftover staged bundles (directories
    /// carrying the in-progress marker) and dispositions each one.
    /// Marker-less `.staging` directories older than one hour are
    /// stale leftovers from interrupted commits and are removed
    /// explicitly; fresh ones are left for a later pass so an
    /// in-flight commit from the previous session is never raced.
    /// Final destinations are never touched. Returns one disposition
    /// per leftover.
    public static func reconcile(stagingRoot: URL) async -> [Disposition] {
        let manager = FileManager.default
        let contents =
            (try? manager.contentsOfDirectory(
                at: stagingRoot, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])) ?? []
        var dispositions: [Disposition] = []
        for url in contents {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if values?.isDirectory == false, url.lastPathComponent.contains(".flattened."), isStale(url) {
                try? manager.removeItem(at: url)
                dispositions.append(.discarded(name: url.lastPathComponent, reason: "stale-flattened"))
                continue
            }
            guard values?.isDirectory == true else {
                continue
            }
            guard url.lastPathComponent.hasSuffix(".staging") else {
                continue
            }
            let marker = url.appendingPathComponent(SourceBundleLayout.inProgressMarker)
            guard manager.fileExists(atPath: marker.path) else {
                if isStale(url) {
                    try? manager.removeItem(at: url)
                    dispositions.append(.discarded(name: url.lastPathComponent, reason: "stale-staging"))
                }
                continue
            }
            dispositions.append(await dispose(url: url, stagingRoot: stagingRoot))
        }
        return dispositions
    }

    /// Lists recovered staging bundles waiting in `stagingRoot/recovered/`.
    public static func recoveredBundles(stagingRoot: URL) -> [URL] {
        let recovered = stagingRoot.appendingPathComponent("recovered", isDirectory: true)
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: recovered, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return contents.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Commits one recovered bundle from `stagingRoot/recovered/` into
    /// `retainedRoot` and deletes the recovered staging directory.
    public static func commitRecoveredBundle(at recoveredURL: URL, retainedRoot: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: retainedRoot, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        let base = "recording-recovered-\(formatter.string(from: Date()))"
        var destination = retainedRoot.appendingPathComponent(
            "\(base).\(SourceBundleLayout.bundleExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = retainedRoot.appendingPathComponent(
                "\(base)-\(counter).\(SourceBundleLayout.bundleExtension)")
            counter += 1
        }
        try await RecordingFinalizer.commitBundle(staged: recoveredURL, destination: destination)
        try? FileManager.default.removeItem(at: recoveredURL)
        return destination
    }

    /// Removes partial-commit temporaries (`*.tmp-<uuid>` siblings of
    /// committed bundles) from the retained-bundle root. Safe only at
    /// launch, when the single-instance guard guarantees no recording
    /// is committing: a live commit would own such a directory.
    public static func sweepPartialCommits(retainedRoot: URL) async {
        let manager = FileManager.default
        let contents =
            (try? manager.contentsOfDirectory(
                at: retainedRoot, includingPropertiesForKeys: nil)) ?? []
        for url in contents where url.lastPathComponent.contains(".tmp-") {
            try? manager.removeItem(at: url)
        }
    }

    /// Removes all inactive staging entries under `stagingRoot`
    /// (`*.staging`, `*.flattened.*`, `recovered/`, `quarantine/`).
    /// No-ops immediately when a recording is active so live takes
    /// are never touched.
    @discardableResult
    public static func clearInactiveStaging(stagingRoot: URL, isRecordingActive: Bool) -> Int {
        guard !isRecordingActive else {
            return 0
        }
        let manager = FileManager.default
        let contents =
            (try? manager.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for url in contents where (try? manager.removeItem(at: url)) != nil {
            removed += 1
        }
        return removed
    }

    private static func isStale(_ url: URL) -> Bool {
        let modified =
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date()
        return Date().timeIntervalSince(modified) > 3600
    }

    private static func dispose(url: URL, stagingRoot: URL) async -> Disposition {
        let manager = FileManager.default
        let name = url.lastPathComponent
        let report = await RecordingFinalizer.verify(bundleURL: url)
        if report.playable {
            let recovered = stagingRoot.appendingPathComponent("recovered", isDirectory: true)
            try? manager.createDirectory(at: recovered, withIntermediateDirectories: true)
            let target = recoveryDestination(name: name, in: recovered)
            do {
                try manager.moveItem(at: url, to: target)
                try? manager.removeItem(
                    at: target.appendingPathComponent(SourceBundleLayout.inProgressMarker))
                return .recovered(name: name)
            } catch {
                return .deferred(name: name, reason: "move-failed")
            }
        }
        // Unfinalized writer output cannot be repaired (no moov atom
        // without a clean finish), but media is never deleted when it
        // exists: writers finish before the manifest is written, so a
        // manifest-missing leftover can still hold complete, playable
        // tracks. An empty leftover (marker only) has nothing to keep.
        let salvageable =
            ((try? manager.contentsOfDirectory(atPath: url.path)) ?? [])
            .filter { $0 != SourceBundleLayout.inProgressMarker }
        if report.issues.contains("manifest") && salvageable.isEmpty {
            try? manager.removeItem(at: url)
            return .discarded(name: name, reason: "no-manifest")
        }
        let quarantine = stagingRoot.appendingPathComponent("quarantine", isDirectory: true)
        try? manager.createDirectory(at: quarantine, withIntermediateDirectories: true)
        let target = recoveryDestination(name: name, in: quarantine)
        do {
            try manager.moveItem(at: url, to: target)
            let reason =
                report.issues.contains("manifest") ? "no-manifest" : report.issues.joined(separator: ",")
            return .quarantined(name: name, reason: reason)
        } catch {
            return .deferred(name: name, reason: "move-failed")
        }
    }

    private static func recoveryDestination(name: String, in directory: URL) -> URL {
        let preferred = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: preferred.path) { return preferred }
        return directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }
}
