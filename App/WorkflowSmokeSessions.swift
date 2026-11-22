#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCapture
    import OCCore
    import OCPlatform
    import OCSettings
    import OCUIOverlay

    /// Synthetic adapters are confined to this Debug UI fixture. The
    /// separate capture/record harnesses still use real TCC and SCK.
    struct WorkflowPermissionBackend: PermissionBackend {
        func query(_ kind: PermissionKind) -> PermissionStatus { .granted }
        func request(_ kind: PermissionKind) async -> PermissionStatus { .granted }
    }

    struct WorkflowDisplayProvider: DisplayProvider {
        let snapshot: DisplaySnapshot
        func currentSnapshots() -> [DisplaySnapshot] { [snapshot] }
    }

    struct WorkflowCaptureGateway: SCKGateway {
        let display: ShareableDisplay
        let image: CGImage
        func shareableContent() async throws -> ShareableContentSnapshot {
            ShareableContentSnapshot(displays: [display], windows: [])
        }
        func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage {
            image
        }
        func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage {
            image
        }
    }

    extension WorkflowSmoke {
        static func modeCases(display: DisplaySnapshot, resultDir: URL) async throws -> [CaseRecord] {
            let snapshot = DisplaySnapshot(displayID: display.displayID, frame: display.frame, scale: 1, isMain: true)
            let image = try fixtureImage(width: Int(display.frame.width), height: Int(display.frame.height))
            let shareable = ShareableDisplay(
                displayID: display.displayID,
                frameQuartzPoints: snapshot.quartzFrame(mainHeightPoints: display.frame.height).framePoints,
                pixelWidth: image.width, pixelHeight: image.height)
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update {
                $0.afterCapture.autoSave = false
                $0.soundsEnabled = false
                $0.historyRetention = .off
                $0.qaoAutoCloseSeconds = nil
                $0.freezeScreen = true
            }
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: WorkflowPermissionBackend()),
                capture: CaptureService(gateway: WorkflowCaptureGateway(display: shareable, image: image)),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("mode-staging")),
                displays: WorkflowDisplayProvider(snapshot: snapshot))
            var records: [CaseRecord] = []
            await session.startCapture(kind: .area)
            let panel = try selectionPanel(session)
            try key(124, to: panel)
            try key(20, to: panel)
            try key(36, to: panel)
            let displayDone = await wait { session.phase == .idle }
            records.append(
                CaseRecord(
                    name: "CAP-02/05 area-to-display",
                    passed: displayDone && session.newestCaptureItem?.kind == .display,
                    details: "Arrow, display chip shortcut and Return delivered a display card through the session"))
            await session.startTextCapture()
            let textPanel = try selectionPanel(session)
            try key(124, to: textPanel)
            try key(18, to: textPanel)
            try key(36, to: textPanel)
            let areaDone = await wait { session.phase == .idle }
            records.append(
                CaseRecord(
                    name: "CAP-05/OCR-01 text-to-image", passed: areaDone && session.newestCaptureItem?.kind == .area,
                    details: "Changing the text entry to Area delivered an image, not an OCR result"))
            records.append(try await scrollModeCase(session))
            records.append(try await recordingTargetCase(session))
            records.append(try await recordingMemoryCase(session, settings: settings, display: snapshot))
            session.qaoModel.closeAll()
            session.qaoController.hide()
            session.toast.hide()
            await session.cancelled()
            return records
        }

        private static func scrollModeCase(_ session: SessionController) async throws -> CaseRecord {
            let count = session.qaoModel.items.count
            await session.startCapture(kind: .area)
            let panel = try selectionPanel(session)
            try key(124, to: panel)
            try key(21, to: panel)
            try key(36, to: panel)
            let setup = await wait { session.scrollSetupPanel != nil }
            if let number = session.scrollSetupPanel?.windowNumber {
                window(number: number)?.performClose(nil)
            }
            let idle = await wait { session.phase == .idle }
            return CaseRecord(
                name: "CAP-04/05 scroll-switch-cancel", passed: setup && idle && session.qaoModel.items.count == count,
                details: "Area-to-Scroll opened setup; closing setup canceled without producing an image")
        }

        private static func recordingTargetCase(_ session: SessionController) async throws -> CaseRecord {
            let count = session.qaoModel.items.count
            await session.startRecording(mode: .display)
            try key(36, to: selectionPanel(session))
            let setup = await wait {
                session.phase == .recordingSetup && session.recordingSetupPanel?.windowNumber != nil
            }
            if let number = session.recordingSetupPanel?.windowNumber {
                window(number: number)?.performClose(nil)
            }
            let idle = await wait { session.phase == .idle }
            return CaseRecord(
                name: "REC-01 display-setup-cancel", passed: setup && idle && session.qaoModel.items.count == count,
                details: "Record Display setup ready: \(setup); idle after close: \(idle); image count unchanged: "
                    + "\(session.qaoModel.items.count == count)")
        }

        private static func recordingMemoryCase(
            _ session: SessionController, settings: SettingsStore, display: DisplaySnapshot
        ) async throws -> CaseRecord {
            let region = CGRect(x: display.frame.minX + 100, y: display.frame.minY + 100, width: 320, height: 180)
            let previousScreenshot = await settings.current().lastCaptureArea
            try await settings.update {
                $0.recording.rememberLastArea = true
                $0.recording.lastRecordingArea = StoredArea(
                    rectAppKit: region, displayID: display.displayID, displayFrame: display.frame)
            }
            await session.startRecording(mode: .record)
            try key(36, to: selectionPanel(session))
            let remembered = await wait { session.phase == .recordingSetup && session.pendingRecordingArea == region }
            session.cancelRecordingSetup()
            let idle = await wait { session.phase == .idle }
            let screenshotPreserved = await settings.current().lastCaptureArea == previousScreenshot
            return CaseRecord(
                name: "REC-01/CAP-06 independent-area-memory", passed: remembered && idle && screenshotPreserved,
                details:
                    "Return reused the saved recording region; cancelling setup left previous-screenshot memory unchanged"
            )
        }

        private static func selectionPanel(_ session: SessionController) throws -> NSWindow {
            guard let number = session.selection?.windowNumbers.first, let panel = window(number: number) else {
                throw OCError(code: .internalInvariant, details: ["case": "missing-selection-panel"])
            }
            return panel
        }

        static func window(number: UInt32) -> NSWindow? {
            NSApplication.shared.windows.first { UInt32(max($0.windowNumber, 0)) == number }
        }

        private static func key(_ code: UInt16, to window: NSWindow) throws {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: code)
            else {
                throw OCError(code: .internalInvariant, details: ["case": "key-event"])
            }
            window.keyDown(with: event)
        }

        static func wait(until predicate: () -> Bool) async -> Bool {
            // Up to 10s so cold Media/CIContext work passes even under coverage instrumentation.
            for _ in 0..<500 {
                if predicate() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return predicate()
        }
    }
#endif
