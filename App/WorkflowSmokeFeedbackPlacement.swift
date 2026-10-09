#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCSettings
    import OCUIOverlay

    extension WorkflowSmoke {
        static func feedbackPlacementCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: SystemPermissionBackend()),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("feedback-staging")))
            defer {
                session.qaoController.hide()
                session.qaoModel.closeAll()
                session.toast.hide()
            }
            let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
            let item = QAOItem(
                kind: .scroll, thumbnail: NSImage(cgImage: image, size: NSSize(width: 96, height: 64)),
                fullImage: image, pixelSize: CGSize(width: image.width, height: image.height),
                byteCount: encoded.byteCount, filename: "Scroll fixture.png",
                prepared: PreparedImage(encoded: encoded, filename: "Scroll fixture.png"), scale: .retina)
            session.qaoModel.insert(item)
            var passed = true
            var details: [String] = []
            for corner in QAOCorner.allCases {
                for size in [QAOCardSize.regular, .compact] {
                    try await settings.update {
                        $0.qaoCorner = corner
                        $0.qaoCardSize = size
                        $0.qaoAutoCloseSeconds = nil
                    }
                    await session.refreshQAO()
                    await settle()
                    session.handleQAO(action: .copyImage, item: item)
                    await settle()
                    let measurement = try feedbackPlacement(session: session, corner: corner)
                    passed = passed && measurement.passed
                    details.append("\(corner.rawValue)/\(size.rawValue): \(measurement.details)")
                }
            }
            return CaseRecord(
                name: "QAO-08/WF-07 card-relative-feedback", passed: passed,
                details: details.joined(separator: "; "))
        }

        private static func feedbackPlacement(
            session: SessionController, corner: QAOCorner
        ) throws -> (passed: Bool, details: String) {
            guard let card = session.qaoController.anchorView?.window,
                let toast = session.toast.visibleFrame, let screen = card.screen
            else { throw OCError(code: .internalInvariant, details: ["case": "feedback-frames"]) }
            let gap: CGFloat
            switch corner {
            case .bottomLeft, .bottomRight: gap = toast.minY - card.frame.maxY
            case .topLeft, .topRight: gap = card.frame.minY - toast.maxY
            }
            let inside = screen.visibleFrame.contains(card.frame) && screen.visibleFrame.contains(toast)
            return (inside && gap >= 4 && gap <= 16, "gap=\(Int(gap))pt, visible bounds=\(inside)")
        }
    }
#endif
