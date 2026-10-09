#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCPlatform
    import OCSettings
    import OCUIOverlay
    import SwiftUI

    extension WorkflowSmoke {
        static func floatingCloseCase() async -> CaseRecord {
            let controller = FloatingPanelController<Text>()
            var closed = false
            controller.onClose = { closed = true }
            controller.show(content: Text(OCAppStrings.countdownTitle), size: NSSize(width: 260, height: 120))
            await settle()
            let panel = NSApplication.shared.windows.first {
                UInt32(max($0.windowNumber, 0)) == controller.windowNumber
            }
            panel?.performClose(nil)
            await settle()
            controller.dismiss()
            return CaseRecord(
                name: "CAP-07/REC-09 panel-close", passed: closed,
                details: "Window close delivered the cancellation callback: \(closed)")
        }

        static func deliveryCases(image: CGImage, resultDir: URL) async throws -> [CaseRecord] {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let folder = resultDir.appendingPathComponent("exports", isDirectory: true).path
            try await settings.update {
                $0.saveFolderPath = folder
                $0.soundsEnabled = false
                $0.qaoAutoCloseSeconds = nil
                $0.historyRetention = .off
            }
            let files = JournaledFileStore(root: resultDir.appendingPathComponent("staging", isDirectory: true))
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: SystemPermissionBackend()), files: files)
            defer {
                session.qaoModel.closeAll()
                session.qaoController.hide()
                session.toast.hide()
            }
            let output = CaptureCoordinator.Output(kind: .area, image: image, scale: .retina, window: nil)
            try await session.nameAndDeliver(output: output, copyRequested: false)
            await settle()
            guard let item = session.newestCaptureItem, let saved = item.savedURL,
                let decoded = SessionController.decodeImage(try Data(contentsOf: saved))
            else {
                throw OCError(code: .internalInvariant, details: ["case": "missing-delivery-card"])
            }
            var records = [
                CaseRecord(
                    name: "WF-05/IO-03 auto-save-delivery",
                    passed: decoded.width == image.width && decoded.height == image.height && item.autoSaved,
                    details: "Default image rules saved a valid file and displayed a retained QAO card")
            ]
            records.append(
                try await transformedCardCase(session: session, settings: settings, item: item, saved: saved))
            records.append(
                try await failedSaveCase(session: session, settings: settings, output: output, dir: resultDir))
            return records
        }

        private static func transformedCardCase(
            session: SessionController, settings: SettingsStore, item: QAOItem, saved: URL
        ) async throws -> CaseRecord {
            try await settings.update { $0.imageFormat = .jpeg }
            try await session.applyTransform(.rotateRight, item: item)
            await settle()
            guard let edited = session.qaoModel.item(id: item.id), let dragURL = session.dragFile(for: edited),
                let dragged = SessionController.decodeImage(try Data(contentsOf: dragURL))
            else {
                throw OCError(code: .internalInvariant, details: ["case": "missing-transformed-card"])
            }
            let editedPixels = try edited.resolvedImage()
            let matches = dragged.width == editedPixels.width && dragged.height == editedPixels.height
            let formatMatches = edited.prepared.encoded.format == item.prepared.encoded.format
            let originalIntact = FileManager.default.fileExists(atPath: saved.path)
            return CaseRecord(
                name: "QAO-05/IO-02 transformed-output", passed: matches && formatMatches && originalIntact,
                details: "Drag matches rotated card: \(matches); format preserved after preference change: "
                    + "\(formatMatches); previous export preserved: \(originalIntact)")
        }

        private static func failedSaveCase(
            session: SessionController, settings: SettingsStore, output: CaptureCoordinator.Output, dir: URL
        ) async throws -> CaseRecord {
            let blocker = dir.appendingPathComponent("not-a-folder")
            try Data([1]).write(to: blocker)
            let folder = blocker.path
            try await settings.update { $0.saveFolderPath = folder }
            let previousCount = session.qaoModel.items.count
            do {
                try await session.nameAndDeliver(output: output, copyRequested: false)
            } catch {
                // The expected recovery is a retained card and feedback;
                // returning an error before presentation loses the capture.
            }
            await settle()
            let retained = session.qaoModel.items.count == previousCount + 1
            let unsaved = session.newestCaptureItem?.savedURL == nil && session.newestCaptureItem?.autoSaved == false
            return CaseRecord(
                name: "WF-05 failed-save-recovery", passed: retained && unsaved,
                details: "Unwritable destination kept a new unsaved card: \(retained && unsaved)")
        }
    }
#endif
