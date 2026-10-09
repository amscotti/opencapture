import Foundation
import OCCore

extension RecordingService {
    /// A failure in one source must not cancel healthy writers and delete
    /// their media. Finish each available track independently before handing
    /// staging to recovery (REC-01/04/05/06).
    func finishAvailableWritersForRecovery() async {
        await settleWriterSegments()
        for writer in [screenWriter, cameraWriter].compactMap({ $0 }) {
            do {
                _ = try await writer.finish()
            } catch {
                OCLog.recording.error("video recovery finalization failed")
            }
        }
        for writer in [micWriter, systemWriter].compactMap({ $0 }) {
            do {
                _ = try await writer.finish()
            } catch {
                OCLog.recording.error("audio recovery finalization failed")
            }
        }
        screenWriter = nil
        cameraWriter = nil
        micWriter = nil
        systemWriter = nil
        if screenFramesWritten > 0, let stagingDir {
            do {
                _ = try await writeJournalAndManifest(staging: stagingDir)
            } catch {
                OCLog.recording.error("recovery metadata write deferred")
            }
        }
    }
}
