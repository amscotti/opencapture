import Foundation
import OCCore
import OCDesign
import OCStudio

/// Runs one export: preset, destination, progress sink, and cancel
/// poll. The progress/cancel closures escape into the async export.
public typealias StudioExportRunner = (
    StudioExportPreset, URL,
    @Sendable @escaping (Double) -> Void,
    @Sendable @escaping () -> Bool
) async throws -> StudioHardware.EncoderReport

/// Export sheet state: preset choice, destination, progress, and
/// cancel. The export captures an immutable revision up front, so
/// edits during rendering create a newer document revision without
/// disturbing the running export.
@Observable @MainActor
public final class StudioExportModel {
    public let id = UUID()
    public var preset: StudioExportPreset = .landscape
    public var destination: URL?
    public var progress: Double = 0
    public var isExporting = false
    public var isFinished = false
    public var errorMessage: String?
    /// Shared-alert presentation of the failure (title, recovery,
    /// Copy details); the sheet keeps the inline line as context
    /// after the alert dismisses.
    public var presentedError: PresentedError?
    public var encoderReport: StudioHardware.EncoderReport?

    /// Runs the export (host-injected; receives the captured
    /// revision inputs). The model owns progress/cancel state.
    public var onExport: StudioExportRunner?
    /// Captures immutable export inputs synchronously at Start (VED-08).
    public var prepareExport: (() throws -> StudioExportRunner)?
    public var onDidFinish: (() -> Void)?

    private let cancelBox = StudioCancelBox()
    private var operationTask: Task<Void, Never>?
    private var activeRun: UUID?

    public init() {}

    public var canStart: Bool {
        destination != nil && !isExporting && (onExport != nil || prepareExport != nil)
    }

    public func requestCancel() {
        cancelBox.request()
    }

    public func start() {
        guard let destination, !isExporting else {
            return
        }
        let runner: StudioExportRunner
        do {
            if let prepareExport {
                runner = try prepareExport()
            } else if let onExport {
                runner = onExport
            } else {
                return
            }
        } catch {
            presentFailure(error)
            return
        }
        let preset = preset
        let run = UUID()
        activeRun = run
        isExporting = true
        isFinished = false
        errorMessage = nil
        presentedError = nil
        progress = 0
        cancelBox.reset()
        let poll = cancelBox.poll()
        operationTask = Task {
            do {
                let report = try await runner(
                    preset, destination,
                    { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.activeRun == run, self.isExporting else { return }
                            self.progress = min(max(value, 0), 1)
                        }
                    },
                    poll)
                encoderReport = report
                isFinished = true
                progress = 1
            } catch {
                presentFailure(error)
            }
            isExporting = false
            activeRun = nil
            operationTask = nil
            onDidFinish?()
        }
    }

    private func presentFailure(_ error: Error) {
        if let typed = error as? OCError, typed.code == .studioExportCancelled { return }
        let typed = (error as? OCError) ?? OCError(code: .studioExportFailed)
        let presented = ErrorPresentation.present(typed)
        errorMessage = error is OCError ? presented.message : StudioStrings.exportFailed
        presentedError = presented
    }
}

/// Cross-thread export cancel flag: the sheet sets it on the main
/// actor, the renderer polls it from its own task. The lock guards
/// every access.
final class StudioCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func request() {
        lock.withLock { flag = true }
    }

    func reset() {
        lock.withLock { flag = false }
    }

    func poll() -> @Sendable () -> Bool {
        { [weak self] in
            guard let self else {
                return true
            }
            return self.lock.withLock { self.flag }
        }
    }
}
