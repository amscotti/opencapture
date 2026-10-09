#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCSettings
    import OCUIOverlay

    private struct WorkflowNoCapturePermission: PermissionBackend {
        func query(_ kind: PermissionKind) -> PermissionStatus { .denied }
        func request(_ kind: PermissionKind) async -> PermissionStatus { .denied }
    }

    extension WorkflowSmoke {
        static func cardOCRCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            try await settings.update { $0.soundsEnabled = false }
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: WorkflowNoCapturePermission()),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("card-ocr-files")))
            let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
            let item = QAOItem(
                kind: .area, thumbnail: NSImage(cgImage: image, size: NSSize(width: 64, height: 36)), fullImage: image,
                pixelSize: CGSize(width: image.width, height: image.height), byteCount: encoded.byteCount,
                filename: "local-ocr.png", prepared: PreparedImage(encoded: encoded, filename: "local-ocr.png"),
                scale: .retina)
            defer {
                session.textResultPanel?.dismiss()
                session.toast.hide()
            }
            try await session.recognizeQAOItem(item)
            await settle()
            return CaseRecord(
                name: "QAO-02/OCR-02 local-card-recognition",
                passed: session.textResultPanel?.visibleFrame != nil && session.phase == .idle,
                details:
                    "A local card reached the Vision review panel while the capture permission backend denied all grants"
            )
        }
    }
#endif
