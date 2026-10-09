#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCExport
    import OCPlatform
    import OCUIOverlay

    extension WorkflowSmoke {
        static func boundedQAOCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let model = QAOModel()
            let controller = QAOController(model: model, onAction: { _, _ in }, dragURL: { _ in nil })
            defer {
                controller.hide()
                model.closeAll()
            }
            let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
            for index in 0..<12 {
                model.insert(
                    QAOItem(
                        kind: .scroll, thumbnail: NSImage(cgImage: image, size: NSSize(width: 24, height: 64)),
                        fullImage: image, pixelSize: CGSize(width: 320, height: 4000),
                        byteCount: encoded.byteCount, filename: "Scroll-\(index).png",
                        prepared: PreparedImage(encoded: encoded, filename: "Scroll-\(index).png"), scale: .retina))
            }
            model.expandedOverflow = true
            let displays = NSScreenDisplayProvider().currentSnapshots()
            controller.refresh(corner: .bottomRight, displays: displays, activeDisplayID: nil)
            await settle()
            guard let window = controller.anchorView?.window, let screen = window.screen else {
                throw OCError(code: .internalInvariant, details: ["case": "bounded-qao"])
            }
            let bounded = screen.visibleFrame.contains(window.frame)
            let details =
                "Expanded \(model.items.count) cards: frame=\(window.frame), usable=\(screen.visibleFrame), bounded=\(bounded)"
            return CaseRecord(name: "QAO-08 bounded-scroll-results", passed: bounded, details: details)
        }
    }
#endif
