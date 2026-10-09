#if DEBUG
    import Foundation
    import OCRecording

    /// Debug-only reconcile smoke harness: runs next-launch staging
    /// reconciliation over a record smoke's staging root and reports one
    /// disposition per leftover. Used by the crash test: after SIGKILL
    /// mid-recording, every leftover must be dispositioned (recovered,
    /// quarantined, or discarded) and no in-progress marker may remain.
    /// Triggered by `--reconcile-smoke <record-dir>`, writing
    /// `<record-dir>/reconcile.json`.
    enum ReconcileSmoke {
        static let argument = "--reconcile-smoke"

        struct DispositionRecord: Codable {
            let kind: String
            let name: String
            let reason: String?
        }

        struct Result: Codable {
            let status: String
            let dispositions: [DispositionRecord]
        }

        /// Runs reconciliation and returns the process exit code (0 with
        /// the report; 1 only when the report cannot be written).
        static func run(recordDir: URL) async -> Int32 {
            let staging = recordDir.appendingPathComponent("staging", isDirectory: true)
            let dispositions = await RecordingReconciler.reconcile(stagingRoot: staging)
            let result = Result(status: "passed", dispositions: dispositions.map(record))
            let url = recordDir.appendingPathComponent("reconcile.json")
            guard let data = try? JSONEncoder().encode(result) else {
                return 1
            }
            do {
                try data.write(to: url)
            } catch {
                return 1
            }
            return 0
        }

        private static func record(_ disposition: RecordingReconciler.Disposition) -> DispositionRecord {
            switch disposition {
            case .recovered(let name):
                return DispositionRecord(kind: "recovered", name: name, reason: nil)
            case .quarantined(let name, let reason):
                return DispositionRecord(kind: "quarantined", name: name, reason: reason)
            case .discarded(let name, let reason):
                return DispositionRecord(kind: "discarded", name: name, reason: reason)
            case .deferred(let name, let reason):
                return DispositionRecord(kind: "deferred", name: name, reason: reason)
            }
        }
    }
#endif
