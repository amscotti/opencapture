#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCSettings
    import OCUIEditor
    import OCUIOverlay

    extension WorkflowSmoke {
        static func annotatePresentationCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let settings = SettingsStore(backend: InMemorySettingsBackend())
            let files = JournaledFileStore(root: resultDir.appendingPathComponent("annotate-staging"))
            let documents = EditorDocumentController(
                settings: settings, pipeline: ExportPipeline(files: files),
                recoveryDirectory: resultDir.appendingPathComponent("annotate-recovery"), appVersion: "ui-fixture")
            let session = SessionController(
                settings: settings, permissions: PermissionService(backend: SystemPermissionBackend()), files: files)
            session.onAnnotateItem = annotationHandler(documents)
            let filename = "Annotate-\(UUID().uuidString).png"
            let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
            let item = QAOItem(
                kind: .area, thumbnail: NSImage(cgImage: image, size: NSSize(width: 96, height: 64)),
                fullImage: image, pixelSize: CGSize(width: image.width, height: image.height),
                byteCount: encoded.byteCount, filename: filename,
                prepared: PreparedImage(encoded: encoded, filename: filename), scale: .retina)
            let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
            _ = other?.activate(options: [])
            await settle()
            let backgrounded = !NSApplication.shared.isActive
            for _ in 0..<5 { session.handleQAO(action: .annotate, item: item) }
            let foreground = await wait {
                documents.openDocumentCount == 1 && NSApplication.shared.isActive
                    && NSApplication.shared.keyWindow?.title == filename
            }
            guard let window = NSApplication.shared.windows.first(where: { $0.title == filename }) else {
                throw OCError(code: .internalInvariant, details: ["case": "annotate-window"])
            }
            let initialState =
                "count=\(documents.openDocumentCount), active=\(NSApplication.shared.isActive), "
                + "key=\(NSApplication.shared.keyWindow === window), visible=\(window.isVisible)"
            defer { window.performClose(nil) }
            window.miniaturize(nil)
            await settle()
            let minimized = window.isMiniaturized
            _ = other?.activate(options: [])
            await settle()
            session.handleQAO(action: .annotate, item: item)
            let restored = await wait {
                !window.isMiniaturized && NSApplication.shared.isActive
                    && NSApplication.shared.keyWindow === window && documents.openDocumentCount == 1
            }
            return CaseRecord(
                name: "ANN-01/QAO-02 annotate-reuse-foreground",
                passed: backgrounded && foreground && minimized && restored,
                details:
                    "Background before request=\(backgrounded), five clicks -> one foreground editor=\(foreground), "
                    + "initial \(initialState), miniaturized=\(minimized), same window restored=\(restored)")
        }

        private static func annotationHandler(_ documents: EditorDocumentController) -> (QAOItem) -> Void {
            { item in
                if let image = try? item.resolvedImage() {
                    documents.openImage(image, name: item.filename, sourceID: item.id)
                }
            }
        }
    }
#endif
