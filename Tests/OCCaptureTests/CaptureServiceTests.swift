import CoreGraphics
import Foundation
import OCCapture
import OCCore
import TestSupport
import Testing

private func frame(_ id: UInt32 = 1, rect: CGRect = CGRect(x: 0, y: 0, width: 64, height: 64), scale: OCScale = .one)
    -> OCDisplayFrame
{
    OCDisplayFrame(displayID: id, framePoints: rect, scale: scale)
}

private func display(_ frame: OCDisplayFrame) -> ShareableDisplay {
    ShareableDisplay(
        displayID: frame.displayID, frameQuartzPoints: frame.framePoints,
        pixelWidth: Int(frame.framePoints.width * frame.scale.pixelsPerPoint),
        pixelHeight: Int(frame.framePoints.height * frame.scale.pixelsPerPoint))
}

private func displayRequest(_ frame: OCDisplayFrame, options: CaptureOptions = CaptureOptions())
    -> DisplayCaptureRequest
{
    DisplayCaptureRequest(
        display: frame, excludingWindowIDs: [900], notchStripPoints: 0, cropNotch: false, options: options)
}

@Suite struct CaptureServiceTests {
    @Test func absentSessionSnapshotRefusesPartialLiveCaptureBeforeIO() async throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let gateway = ScriptedCaptureGateway(displays: [display(frame())], images: [1: image])
        let request = AreaCaptureRequest(
            selection: SpanningSelection(
                rectPoints: CGRect(x: 0, y: 0, width: 128, height: 64), displayIDs: [1, 2], outputScale: .one),
            displays: [frame()], excludingWindowIDs: [], options: CaptureOptions())
        do {
            _ = try await CaptureService(gateway: gateway).captureArea(request)
            Issue.record("CAP-16: missing session coverage must not become a partial screenshot")
        } catch let error as OCError {
            #expect(error.code == .captureTargetGone)
        }
        #expect(await gateway.contentCalls == 0)
    }

    @Test func rawFreezeGrabRetainsNativePixelsUntilFinalAssembly() async throws {
        let main = frame(rect: CGRect(x: 10, y: 20, width: 32, height: 32), scale: .retina)
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let gateway = ScriptedCaptureGateway(displays: [display(main)], images: [1: image])
        let source = try await CaptureService(gateway: gateway).grabDisplayRaw(display: main, excludingWindowIDs: [700])
        #expect(source.image === image, "CAP-08: a raw frozen source cannot be resampled before selection")
        #expect(source.scale == .retina && source.coveragePoints == main.framePoints)
        #expect(source.capturedAt > 0)
        #expect(await gateway.displayCalls == [.init(id: 1, excluded: [700])])
    }

    @Test func cursorIsCompositedAfterRetinaDownscaleInDesktopCoordinates() async throws {
        let main = frame(rect: CGRect(x: 100, y: 200, width: 32, height: 32), scale: .retina)
        let black = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 0))
        let cursor = try #require(SyntheticCaptureImage.solid(width: 8, height: 8, red: 1, green: 1, blue: 1))
        let gateway = ScriptedCaptureGateway(displays: [display(main)], images: [1: black])
        let stamp = CursorStamp(
            image: cursor, hotspot: .zero, positionQuartzPoints: CGPoint(x: 104, y: 206), scale: .retina)
        let result = try await CaptureService(gateway: gateway).captureDisplay(
            displayRequest(
                main, options: CaptureOptions(cursor: .include, cursorStamp: stamp, retina: .scaled1x)))
        #expect(result.cursorApplied && result.downscaledTo1x && result.pixelSize == CGSize(width: 32, height: 32))
        #expect(
            SyntheticCaptureImage.pixel(result.image, pointX: 5, pointY: 7)?.red == 255,
            "CAP-09/14: origin and scale apply exactly once")
        #expect(SyntheticCaptureImage.pixel(result.image, pointX: 25, pointY: 25)?.red == 0)
    }

    @Test func areaSelectsOnlyTargetDisplaysAndForwardsChromeExclusions() async throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let main = frame()
        let unused = frame(2, rect: CGRect(x: 64, y: 0, width: 64, height: 64))
        let gateway = ScriptedCaptureGateway(displays: [display(main), display(unused)], images: [1: card, 2: card])
        let service = CaptureService(gateway: gateway)
        let request = AreaCaptureRequest(
            selection: SpanningSelection(
                rectPoints: CGRect(x: 0, y: 32, width: 32, height: 32), displayIDs: [1], outputScale: .one),
            displays: [main, unused], excludingWindowIDs: [900, 901], options: CaptureOptions())
        let result = try await service.captureArea(request)
        #expect(result.kind == .area)
        #expect(result.pixelSize == CGSize(width: 32, height: 32))
        let pixel = try #require(SyntheticCaptureImage.pixel(result.image, pointX: 4, pointY: 4))
        #expect(pixel.blue == 255 && pixel.red == 0, "CAP-01: source coordinates must not be vertically mirrored")
        #expect(await gateway.displayCalls == [.init(id: 1, excluded: [900, 901])])
        #expect(result.sources.map(\.origin) == [.display(displayID: 1)])
    }

    @Test func spanningMixedScaleCapturePreservesOrderingAndProvenance() async throws {
        let left = frame(1, rect: CGRect(x: 0, y: 0, width: 32, height: 32), scale: .retina)
        let right = frame(2, rect: CGRect(x: 32, y: 0, width: 32, height: 32))
        let red = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 1, green: 0, blue: 0))
        let blue = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 0, green: 0, blue: 1))
        let gateway = ScriptedCaptureGateway(displays: [display(left), display(right)], images: [1: red, 2: blue])
        let result = try await CaptureService(gateway: gateway).captureArea(
            AreaCaptureRequest(
                selection: SpanningSelection(
                    rectPoints: CGRect(x: 16, y: 0, width: 32, height: 32), displayIDs: [1, 2], outputScale: .retina),
                displays: [left, right], excludingWindowIDs: [], options: CaptureOptions()))
        #expect(result.pixelSize == CGSize(width: 64, height: 64), "CAP-16: one output scale governs all tiles")
        #expect(result.sources.map(\.origin) == [.display(displayID: 1), .display(displayID: 2)])
        #expect(SyntheticCaptureImage.pixel(result.image, pointX: 4, pointY: 4)?.red == 255)
        #expect(SyntheticCaptureImage.pixel(result.image, pointX: 60, pointY: 4)?.blue == 255)
    }

    @Test func displayNormalizationReportsItsActualExportProfile() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try #require(SyntheticCaptureImage.quadrantCard(space: space))
        let main = frame(rect: CGRect(x: 0, y: 0, width: 32, height: 32), scale: .retina)
        let gateway = ScriptedCaptureGateway(displays: [display(main)], images: [1: image])
        let result = try await CaptureService(gateway: gateway).captureDisplay(
            displayRequest(
                main, options: CaptureOptions(retina: .scaled1x, color: .convertToSRGB)))
        #expect(result.downscaledTo1x && result.scale == .one)
        #expect(result.pixelSize == CGSize(width: 32, height: 32))
        #expect(
            result.profile == .sRGB, "CAP-15: metadata must describe the normalized output, not the pristine source")
        #expect(OCColorPolicy.classify(result.image.colorSpace) == .sRGB)
        #expect(OCColorPolicy.classify(result.sources[0].image.colorSpace) == .displayP3)
    }

    @Test func notchCroppingRemapsCursorAndSourceCoverage() async throws {
        let image = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 0))
        let cursor = try #require(SyntheticCaptureImage.solid(width: 4, height: 4, red: 1, green: 1, blue: 1))
        let main = frame(rect: CGRect(x: 100, y: 200, width: 64, height: 64))
        let gateway = ScriptedCaptureGateway(displays: [display(main)], images: [1: image])
        let service = CaptureService(gateway: gateway)
        let stamp = CursorStamp(
            image: cursor, hotspot: .zero, positionQuartzPoints: CGPoint(x: 104, y: 202), scale: .one)
        let result = try await service.captureDisplay(
            DisplayCaptureRequest(
                display: main, excludingWindowIDs: [], notchStripPoints: 8, cropNotch: true,
                options: CaptureOptions(cursor: .include, cursorStamp: stamp)))
        #expect(result.image.height == 56)
        #expect(
            !result.cursorApplied, "CAP-02/09: a cursor in the removed strip must not be drawn into retained pixels")
        #expect(result.sources[0].coveragePoints == CGRect(x: 100, y: 208, width: 64, height: 56))
        let frozen = try await service.frozenDisplay(
            source: CapturedSource(
                origin: .display(displayID: 1), image: image, capturedAt: 1, coveragePoints: main.framePoints,
                scale: .one),
            options: CaptureOptions(cursor: .include, cursorStamp: stamp), notchStripPoints: 8)
        #expect(!frozen.cursorApplied)
        #expect(frozen.sources[0].coveragePoints == result.sources[0].coveragePoints)
    }

    @Test func frozenCaptureUsesOnlyStoredPixelsAndTimestamps() async throws {
        let stored = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 1, green: 0, blue: 0))
        let live = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 1))
        let gateway = ScriptedCaptureGateway(displays: [display(frame())], images: [1: live])
        let service = CaptureService(gateway: gateway)
        let source = CapturedSource(
            origin: .display(displayID: 1), image: stored, capturedAt: 42, coveragePoints: frame().framePoints,
            scale: .one)
        let result = try await service.frozenArea(
            sources: [source],
            selection: SpanningSelection(
                rectPoints: CGRect(x: 0, y: 0, width: 32, height: 32), displayIDs: [1], outputScale: .one),
            options: CaptureOptions())
        #expect(result.sources[0].capturedAt == 42)
        #expect(SyntheticCaptureImage.pixel(result.image, pointX: 4, pointY: 4)?.red == 255)
        let contentCalls = await gateway.contentCalls
        let displayCalls = await gateway.displayCalls
        #expect(contentCalls == 0 && displayCalls.isEmpty, "CAP-08: confirmation must never recapture")
        let full = try await service.frozenDisplay(source: source, options: CaptureOptions())
        #expect(full.pixelSize == CGSize(width: 64, height: 64))
    }

    @Test func incompleteFrozenCoverageFailsInsteadOfPublishingABlankTile() async throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let gateway = ScriptedCaptureGateway(displays: [], images: [:])
        let source = CapturedSource(
            origin: .display(displayID: 1), image: image, capturedAt: 1, coveragePoints: frame().framePoints,
            scale: .one)
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 0, y: 0, width: 128, height: 64), displayIDs: [1, 2], outputScale: .one)
        await #expect(throws: OCError.self) {
            try await CaptureService(gateway: gateway).frozenArea(
                sources: [source], selection: selection, options: CaptureOptions())
        }
    }

    @Test func disappearedDisplayFailsBeforeCapture() async throws {
        let gateway = ScriptedCaptureGateway(displays: [], images: [:])
        do {
            _ = try await CaptureService(gateway: gateway).captureDisplay(displayRequest(frame()))
            Issue.record("CAP-16: missing display must not remap to another target")
        } catch let error as OCError {
            #expect(error.code == .captureTargetGone)
        }
        #expect(await gateway.displayCalls.isEmpty)
    }

    @Test func permissionFailureKeepsItsRecoveryCode() async throws {
        let error = OCError(code: .capturePermissionDenied, recovery: .openSettings)
        let gateway = ScriptedCaptureGateway(displays: [display(frame())], images: [:], failure: error)
        await #expect(throws: error) {
            try await CaptureService(gateway: gateway).captureDisplay(displayRequest(frame()))
        }
    }

    @Test func cancellationBeforeCaptureDoesNoPlatformWork() async throws {
        let gateway = ScriptedCaptureGateway(displays: [display(frame())], images: [:])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CaptureService(gateway: gateway).grabDisplayRaw(display: frame(), excludingWindowIDs: [])
        }
        do {
            _ = try await task.value
            Issue.record("CAP-01: a canceled request must not return a capture")
        } catch is CancellationError {}
        #expect(await gateway.contentCalls == 0)
    }

    @Test func cancellationDuringCaptureDoesNotPublishAResult() async throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let gateway = ScriptedCaptureGateway(displays: [display(frame())], images: [1: image], cancelAfterCapture: true)
        let task = Task { try await CaptureService(gateway: gateway).captureDisplay(displayRequest(frame())) }
        do {
            _ = try await task.value
            Issue.record("CAP-01: completion after cancellation must not publish an image")
        } catch is CancellationError {}
    }

    @Test func windowCaptureUsesRequestedResolutionAndRefusesMismatchedTarget() async throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let window = ShareableWindow(
            windowID: 7, title: nil, appBundleID: nil, appName: nil,
            frameQuartzPoints: CGRect(x: -10, y: 20, width: 32, height: 32), isOnScreen: true, layer: 0)
        let gateway = ScriptedCaptureGateway(displays: [], images: [:], windowImage: image)
        let service = CaptureService(gateway: gateway)
        let result = try await service.captureWindow(
            WindowCaptureRequest(windowID: 7, scale: .retina, options: CaptureOptions(retina: .scaled1x)),
            window: window)
        #expect(await gateway.requestedWindowSize == CGSize(width: 64, height: 64))
        #expect(result.pixelSize == CGSize(width: 32, height: 32))
        #expect(result.sources[0].origin == .window(windowID: 7))
        await #expect(throws: OCError.self) {
            try await service.captureWindow(
                WindowCaptureRequest(windowID: 99, scale: .one, options: CaptureOptions()), window: window)
        }
    }
}
