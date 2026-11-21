import AppKit
import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCDesign
import OCExport
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCText
import OCUIEditor
import OCUIOverlay

/// URL-direct capture and image helpers for the live session:
/// non-interactive region/display captures for URL commands plus
/// shared decode/encode helpers.
extension SessionController {
    // MARK: - URL-direct capture

    /// Direct (non-interactive) capture for URL commands. A region
    /// captures that area; a display index captures that display;
    /// otherwise the interactive overlay opens in the requested mode.
    /// Output-action parameters apply to direct captures; interactive
    /// captures follow the configured rules.
    func urlCapture(
        mode: URLCommand.CaptureMode?, region: URLCommand.Region?, display: Int?,
        copy: Bool?, save: Bool?
    ) async {
        guard !isBusy else {
            noteBusy()
            return
        }
        // Claim the phase before the first await: `application(open:)`
        // can deliver two capture URLs in one event, and both would
        // otherwise pass the busy check before either sets a phase.
        phase = .capturing
        guard await permissions.verifyCaptureAccess() else {
            phase = .idle
            AlertPresenter.show(OCError(code: .capturePermissionDenied, recovery: .openSettings))
            return
        }
        snapshots = displays.currentSnapshots()
        guard snapshots.first != nil else {
            phase = .idle
            AlertPresenter.show(OCError(code: .displayUnavailable))
            return
        }
        // Interactive fallback: no direct target was given.
        guard region != nil || display != nil else {
            let kind = mode?.captureKind ?? .area
            phase = .idle
            await startCapture(kind: kind)
            return
        }
        do {
            guard let output = try await executeURLDirectCapture(region: region, display: display) else {
                phase = .idle
                return
            }
            try await nameAndDeliver(
                output: output, copyRequested: false, copyOverride: copy, saveOverride: save)
            phase = .idle
        } catch let ocError as OCError {
            abort(with: ocError)
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
        } catch {
            abort(with: OCError(code: .captureFailed, recovery: .retry))
        }
    }

    /// Runs a direct region/display capture for URL commands. Returns
    /// nil when the countdown is cancelled (already reset).
    private func executeURLDirectCapture(
        region: URLCommand.Region?, display: Int?
    ) async throws -> CaptureCoordinator.Output? {
        let snapshot = await settings.current()
        guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
            throw OCError(code: .displayUnavailable)
        }
        coordinator.begin(snapshots: snapshots, mainHeight: main.frame.height)
        frontAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        guard await runCountdownIfNeeded(snapshot: snapshot) else {
            await coordinator.reset()
            return nil
        }
        // Overlay exclusion only: URL captures follow the session's
        // execute-time exclusions, not per-mode desktop filtering.
        let excluding = overlayWindowIDs()
        if snapshot.freezeScreen {
            try await coordinator.freeze(excluding: excluding)
        }
        let result = try urlDirectResult(region: region, display: display)
        return try await withEnvironment(snapshot: snapshot) {
            try await coordinator.execute(
                result: result,
                inputs: CaptureCoordinator.Inputs(
                    options: captureOptions(snapshot: snapshot),
                    framing: snapshot.windowFraming,
                    cropNotch: snapshot.cropNotchOnFullscreen,
                    freezeEnabled: snapshot.freezeScreen,
                    excludingWindowIDs: excluding))
        }
    }

    private func urlDirectResult(region: URLCommand.Region?, display: Int?) throws -> SelectionResult {
        if let region {
            // URL regions arrive top-left origin in points; the
            // executor takes AppKit desktop points (bottom-left).
            let height = coordinator.mainHeight
            let rect = CGRect(
                x: CGFloat(region.minX),
                y: height - CGFloat(region.minY) - CGFloat(region.height),
                width: CGFloat(region.width), height: CGFloat(region.height))
            storeArea(rect)
            return .area(rectAppKit: rect)
        }
        if let display {
            guard display < snapshots.count else {
                throw OCError(code: .displayUnavailable)
            }
            return .display(displayID: snapshots[display].displayID)
        }
        throw OCError(code: .invalidSelection)
    }

    // MARK: - Image helpers

    static func decodeImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// PNG-encodes a flattened image for pin assets (AppKit-only, no
    /// ImageIO import needed at this layer).
    static func pngData(_ image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }

}

extension URLCommand.CaptureMode {
    fileprivate var captureKind: CaptureKind {
        switch self {
        case .area: return .area
        case .window: return .window
        case .display: return .display
        }
    }
}
