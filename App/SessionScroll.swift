import AppKit
import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCPlatform
import OCScroll
import OCSettings
import OCUIOverlay

/// Live region frames for the scroll stitcher. The grab closure runs
/// on the session (main) actor; the stitcher only sees images.
struct RegionFrameSource: ScrollFrameSource {
    let grab: @Sendable () async throws -> CGImage

    func captureFrame() async throws -> CGImage {
        try await grab()
    }
}

/// Automatic-scroll driver over posted wheel events. The `pixels`
/// argument arrives in device pixels; the driver converts to points
/// for the event poster. Each event targets the selected content,
/// independently of the setup button's pointer location. The trust
/// check lives in the poster and throws
/// before anything posts.
struct WheelScrollDriver: ScrollDriver {
    let poster: any ScrollWheelPoster
    let scale: Double

    func scrollStep(axis: ScrollAxis, pixels: Int, at point: CGPoint) async throws {
        let points = Int((Double(pixels) / max(scale, 1)).rounded())
        try poster.postScroll(points: points, horizontally: axis == .horizontal, at: point)
    }
}

/// Scrolling-capture flow for the live session: setup panel, then a
/// manual or automatic run behind a progress panel, then normal
/// naming and delivery of the stitched image.
extension SessionController {
    func runScrollCapture(region: CGRect, snapshot: OCSettingsSnapshot) {
        phase = .capturing
        let setup = ScrollSetupModel(snapshot: snapshot)
        let panel = FloatingPanelController<ScrollSetupView>()
        scrollSetupPanel = panel
        panel.onClose = { [weak self] in
            Task { [weak self] in await self?.cancelScrollSetup() }
        }
        panel.show(
            content: ScrollSetupView(
                model: setup,
                onStart: { [weak self] in
                    // The setup model is main-actor state; only its
                    // Sendable values cross into the run task.
                    let direction = setup.direction
                    let mode = setup.mode
                    let speed = setup.speed
                    Task { [weak self] in
                        await self?.startScrollRun(
                            region: region, direction: direction, mode: mode, speed: speed)
                    }
                },
                onCancel: { [weak self] in
                    Task { [weak self] in await self?.cancelScrollSetup() }
                }),
            size: NSSize(width: 340, height: 340),
            title: OCOverlayStrings.scrollSetupTitle)
    }

    private func cancelScrollSetup() async {
        scrollSetupPanel?.dismiss()
        scrollSetupPanel = nil
        await coordinator.reset()
        phase = .idle
    }

    private func startScrollRun(
        region: CGRect, direction: ScrollDirection, mode: ScrollCaptureMode, speed: Double
    ) async {
        scrollSetupPanel?.dismiss()
        scrollSetupPanel = nil
        let snapshot = await settings.current()
        let scale = displayScale(for: region)
        let configuration: ScrollSession.Configuration
        do {
            configuration = try scrollConfiguration(
                region: region, direction: direction, speed: speed, scale: scale, snapshot: snapshot)
        } catch {
            failScrollRun(with: (error as? OCError) ?? OCError(code: .scrollBoundsExceeded))
            return
        }
        let progress = ScrollProgressModel()
        progress.showsCaptureButton = mode == .manual
        showScrollProgressPanel(model: progress, region: region)
        let source = scrollFrameSource(region: region, snapshot: snapshot)
        let session = ScrollSession(configuration: configuration, frameSource: source)
        scrollStopRequested = false
        await performScrollRun(
            session: session,
            run: ScrollRun(
                mode: mode, speed: speed, scale: scale,
                point: scrollTargetPoint(region: region)),
            progress: progress)
    }

    private func performScrollRun(
        session: ScrollSession, run: ScrollRun, progress: ScrollProgressModel
    ) async {
        let scale = run.scale
        do {
            let result = try await runScrollSession(session: session, progress: progress, run: run)
            finishScrollProgress()
            guard result.frameCount >= 2 else {
                // A single viewport frame means the target never
                // scrolled: delivering it as a "scroll capture" hides
                // the failure (CAP-04). Real movement stitches ≥2.
                failScrollRun(with: OCError(code: .scrollNoProgress))
                return
            }
            try await deliverScrollOutput(result.image, scale: scale)
        } catch let ocError as OCError {
            // Stitch failures still deliver the gathered prefix with a
            // warning: a partial capture beats an abort that discards
            // minutes of scrolling (CAP-04 partial delivery). The
            // notice names the cause instead of implying length.
            let deliverable: OCError.Code = {
                switch ocError.code {
                case .scrollBoundsExceeded, .scrollSeamMismatch, .scrollNoOverlap:
                    return ocError.code
                default:
                    return .captureFailed
                }
            }()
            if deliverable != .captureFailed,
                let prefix = try? await session.finish(), prefix.frameCount >= 2
            {
                finishScrollProgress()
                let notice =
                    deliverable == .scrollBoundsExceeded
                    ? OCOverlayStrings.scrollLengthWarning : OCOverlayStrings.scrollPartialNotice
                toastNearQAO(notice, style: .warning)
                do {
                    try await deliverScrollOutput(prefix.image, scale: scale, thenIdle: true)
                } catch {
                    failScrollRun(with: (error as? OCError) ?? OCError(code: .outputFailed, recovery: .retry))
                }
                return
            }
            failScrollRun(with: ocError)
            return
        } catch is CancellationError {
            failScrollRun(with: OCError(code: .captureCancelled))
            return
        } catch {
            failScrollRun(with: OCError(code: .captureFailed, recovery: .retry))
            return
        }
        phase = .idle
    }

    /// Delivers one stitched scroll image through naming/output. The
    /// partial path sets idle itself (its caller already returned).
    private func deliverScrollOutput(_ image: CGImage, scale: Double, thenIdle: Bool = false) async throws {
        try await nameAndDeliver(
            output: CaptureCoordinator.Output(
                kind: .scroll, image: image,
                scale: OCScale(pixelsPerPoint: scale), window: nil),
            copyRequested: false,
            formatOverride: pendingFormatOverride)
        pendingFormatOverride = nil
        pendingFramingOverride = nil
        if thenIdle {
            phase = .idle
        }
    }

    /// One scroll run's mode, driver tuning, and target point.
    private struct ScrollRun {
        var mode: ScrollCaptureMode
        var speed: Double
        var scale: Double
        var point: CGPoint
    }

    private func scrollConfiguration(
        region: CGRect, direction: ScrollDirection, speed: Double,
        scale: Double, snapshot: OCSettingsSnapshot
    ) throws -> ScrollSession.Configuration {
        let axis: ScrollAxis = direction == .vertical ? .vertical : .horizontal
        let regionPoints = axis == .vertical ? region.height : region.width
        let stepPixels = try ScrollPacing.stepPixels(
            viewportPoints: regionPoints, pixelsPerPoint: scale, speed: speed)
        return ScrollSession.Configuration(
            axis: axis, stepPixels: stepPixels,
            speed: speed, warningLengthPixels: snapshot.scrollWarningLengthPixels)
    }

    private func showScrollProgressPanel(model: ScrollProgressModel, region: CGRect) {
        let panel = FloatingPanelController<ScrollProgressView>()
        scrollProgressPanel = panel
        panel.onClose = { [weak self] in
            Task { @MainActor [weak self] in
                // Red-X stops and stitches what is held: closing the
                // panel never discards gathered frames.
                self?.scrollStopRequested = true
            }
        }
        panel.show(
            content: ScrollProgressView(model: model),
            size: NSSize(width: 300, height: 190),
            title: OCOverlayStrings.scrollProgressTitle, avoiding: region)
    }

    private func excludingWindowIDsWithProgress() -> [UInt32] {
        var excluding = overlayWindowIDs()
        if let number = scrollProgressPanel?.windowNumber {
            excluding.append(number)
        }
        return excluding
    }

    private func scrollFrameSource(
        region: CGRect, snapshot: OCSettingsSnapshot
    ) -> RegionFrameSource {
        var options = captureOptions(snapshot: snapshot)
        options.cursor = .exclude
        return RegionFrameSource { @MainActor [weak self] in
            guard let self else {
                throw OCError(code: .captureCancelled)
            }
            return try await self.coordinator.grabAreaLive(
                rectAppKit: region, options: options,
                excludingWindowIDs: self.excludingWindowIDsWithProgress()
            ).image
        }
    }

    private func scrollTargetPoint(region: CGRect) -> CGPoint {
        let candidates = [
            CGPoint(x: region.midX, y: region.midY),
            CGPoint(x: region.minX + region.width / 4, y: region.midY),
            CGPoint(x: region.maxX - region.width / 4, y: region.midY),
            CGPoint(x: region.midX, y: region.maxY - region.height / 4),
        ]
        let target =
            candidates.first { !(scrollProgressPanel?.visibleFrame?.contains($0) ?? false) }
            ?? CGPoint(x: region.midX, y: region.midY)
        let quartz = OCGeometry.appKitToQuartz(
            CGRect(origin: target, size: .zero), mainHeightPoints: coordinator.mainHeight)
        return CGPoint(x: quartz.midX, y: quartz.midY)
    }

    private func runScrollSession(
        session: ScrollSession, progress: ScrollProgressModel, run: ScrollRun
    ) async throws -> ScrollResult {
        if run.mode == .manual {
            return try await runManualScroll(session: session, progress: progress)
        }
        let driver = WheelScrollDriver(
            poster: LiveScrollWheelPoster(), scale: run.scale)
        return try await runAutomaticScrollOrDegrade(
            session: session, driver: driver, progress: progress, at: run.point)
    }

    /// Optional event-post access and ambiguous auto alignment degrade to
    /// manual capture without losing the selected region or accepted frames.
    func runAutomaticScrollOrDegrade(
        session: ScrollSession, driver: any ScrollDriver, progress: ScrollProgressModel, at point: CGPoint
    ) async throws -> ScrollResult {
        do {
            return try await runAutomaticScroll(session: session, driver: driver, progress: progress, at: point)
        } catch let error as OCError where error.code == .scrollDriverUnavailable || error.code == .scrollNoOverlap {
            progress.showsCaptureButton = true
            toastNearQAO(OCOverlayStrings.scrollManualFallback, style: .warning)
            return try await runManualScroll(session: session, progress: progress)
        }
    }

    private func finishScrollProgress() {
        scrollProgressPanel?.dismiss()
        scrollProgressPanel = nil
    }

    private func failScrollRun(with error: OCError) {
        finishScrollProgress()
        abort(with: error)
    }

    /// Manual run: one frame per capture press. Identical frames mean
    /// the user has not scrolled yet: toast a hint and keep going
    /// instead of aborting the session.
    private func runManualScroll(
        session: ScrollSession, progress: ScrollProgressModel
    ) async throws -> ScrollResult {
        let existing = await session.progress
        if existing.frameCount == 0 {
            updateScrollProgress(progress, try await session.captureNext())
        } else {
            updateScrollProgress(progress, existing)
        }
        while !progress.stopRequested && !progress.finishRequested && !scrollStopRequested {
            try await Task.sleep(nanoseconds: 100_000_000)
            guard progress.takeCaptureRequest() else {
                continue
            }
            do {
                updateScrollProgress(progress, try await session.captureNext())
            } catch let ocError as OCError where ocError.code == .scrollNoProgress {
                toastNearQAO(OCOverlayStrings.scrollNoProgress, style: .warning)
            } catch let ocError as OCError
                where ocError.code == .scrollBoundsExceeded || ocError.code == .scrollSeamMismatch
                || ocError.code == .scrollNoOverlap
            {
                // A resized window or ambiguous seam ends the run, but
                // the frames gathered so far still deliver.
                toastNearQAO(OCOverlayStrings.scrollPartialNotice, style: .warning)
                break
            }
        }
        return try await session.finish()
    }

    /// Automatic run: the stitcher scrolls until content ends while a
    /// watcher resolves when the user asks to stop. Whichever finishes
    /// first wins; stopping stitches the frames gathered so far.
    private func runAutomaticScroll(
        session: ScrollSession, driver: any ScrollDriver,
        progress: ScrollProgressModel, at point: CGPoint
    ) async throws -> ScrollResult {
        try await withThrowingTaskGroup(of: ScrollResult?.self) { group in
            group.addTask {
                try await session.runAutomatic(driver: driver, at: point) { update in
                    Task { @MainActor [weak self, weak progress] in
                        guard let self, let progress else {
                            return
                        }
                        self.updateScrollProgress(progress, update)
                    }
                }
            }
            group.addTask { [weak self, weak progress] in
                guard let self else {
                    return ScrollResult?.none
                }
                return await self.waitForScrollStop(progress: progress)
            }
            for try await value in group {
                group.cancelAll()
                if let value {
                    return value
                }
                return try await session.finish()
            }
            throw OCError(code: .captureCancelled)
        }
    }

    /// Resolves when the user asks to stop or the model goes away.
    /// The group cancels this watcher when the run ends on its own:
    /// without the cancellation check it would spin on an
    /// instantly-throwing sleep and hang group exit.
    private func waitForScrollStop(progress: ScrollProgressModel?) async -> ScrollResult? {
        while true {
            if Task.isCancelled {
                return nil
            }
            guard let progress else {
                return nil
            }
            if progress.stopRequested || progress.finishRequested {
                return nil
            }
            if scrollStopRequested {
                return nil
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func updateScrollProgress(_ model: ScrollProgressModel, _ progress: ScrollProgress) {
        guard progress.frameCount >= model.frames else { return }
        model.frames = progress.frameCount
        model.lengthPixels = progress.lengthPixels
        if progress.warned {
            model.warned = true
        }
    }

    private func displayScale(for regionAppKit: CGRect) -> Double {
        let frames = snapshots.map(\.geometryFrame)
        return OCGeometry.classifySelection(regionAppKit, displays: frames)?
            .outputScale.pixelsPerPoint ?? 1
    }
}
