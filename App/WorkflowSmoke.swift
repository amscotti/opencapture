#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCore
    import OCDesign
    import OCExport
    import OCPlatform
    import OCSettings
    import OCUIOverlay

    /// Exercises displayed capture panels with synthetic content through
    /// real AppKit display cycles. Unlike engine-only smoke tests this
    /// catches layout exceptions that happen after a window is shown.
    @MainActor
    enum WorkflowSmoke {
        static let argument = "--workflow-smoke"

        struct CaseRecord: Codable {
            let name: String
            let passed: Bool
            let details: String
        }

        struct Result: Codable {
            let status: String
            let activeCase: String?
            let reason: String?
            let cases: [CaseRecord]
        }

        static func run(resultDir: URL) async -> Int32 {
            do {
                try FileManager.default.createDirectory(at: resultDir, withIntermediateDirectories: true)
                let displays = NSScreenDisplayProvider().currentSnapshots()
                guard let display = displays.first(where: { $0.isMain }) ?? displays.first else {
                    try write(
                        Result(status: "blocked", activeCase: nil, reason: "no displays", cases: []), to: resultDir)
                    return 2
                }
                let image = try fixtureImage()
                var records: [CaseRecord] = []
                records.append(contentsOf: commandCases())
                try checkpoint("selection-presentation", records: records, dir: resultDir)
                records.append(await selectionCase(display: display, image: image))
                try checkpoint("qao-presentation", records: records, dir: resultDir)
                records.append(try await qaoCase(display: display, image: image))
                try checkpoint("capture-feedback", records: records, dir: resultDir)
                records.append(await toastCase(display: display))
                try checkpoint("card-relative-feedback", records: records, dir: resultDir)
                records.append(try await feedbackPlacementCase(image: image, resultDir: resultDir))
                try checkpoint("bounded-scroll-results", records: records, dir: resultDir)
                records.append(try await boundedQAOCase(image: image, resultDir: resultDir))
                try checkpoint("manual-scroll-fallback", records: records, dir: resultDir)
                records.append(try await scrollFallbackCase(resultDir: resultDir))
                try checkpoint("panel-close", records: records, dir: resultDir)
                records.append(await floatingCloseCase())
                try checkpoint("capture-delivery", records: records, dir: resultDir)
                records.append(contentsOf: try await deliveryCases(image: image, resultDir: resultDir))
                try checkpoint("staging-recovery", records: records, dir: resultDir)
                records.append(try await stagingFailureCase(image: image, resultDir: resultDir))
                records.append(try await movieSaveFailureCase(image: image, resultDir: resultDir))
                try checkpoint("mode-routing", records: records, dir: resultDir)
                records.append(contentsOf: try await modeCases(display: display, resultDir: resultDir))
                records = try await localValidationCases(
                    records: records, display: display, image: image, resultDir: resultDir)
                try checkpoint("settings-presentation", records: records, dir: resultDir)
                records.append(await settingsCase(resultDir: resultDir))
                try checkpoint("pin-history", records: records, dir: resultDir)
                records.append(try await pinHistoryCase(image: image, display: display, resultDir: resultDir))
                records = try await documentCases(records: records, image: image, resultDir: resultDir)
                records = try await orchestrationCases(
                    records: records, display: display, image: image, resultDir: resultDir)
                let passed = records.allSatisfy(\.passed)
                try write(
                    Result(status: passed ? "passed" : "failed", activeCase: nil, reason: nil, cases: records),
                    to: resultDir)
                return passed ? 0 : 1
            } catch {
                writeFailure(error, to: resultDir)
                return 1
            }
        }

        private static func localValidationCases(
            records: [CaseRecord], display: DisplaySnapshot, image: CGImage, resultDir: URL
        ) async throws -> [CaseRecord] {
            var completed = records
            try checkpoint("recording-chrome", records: completed, dir: resultDir)
            completed.append(try await recordingChromeCase(display: display))
            try checkpoint("recording-startup-ownership", records: completed, dir: resultDir)
            completed.append(await recordingStartupOwnershipCase(resultDir: resultDir))
            try checkpoint("local-card-ocr", records: completed, dir: resultDir)
            completed.append(try await cardOCRCase(image: image, resultDir: resultDir))
            try checkpoint("native-image-drag-lifetime", records: completed, dir: resultDir)
            completed.append(try await imageDragLifetimeCase(image: image, resultDir: resultDir))
            try checkpoint("native-movie-drag-lifetime", records: completed, dir: resultDir)
            completed.append(try await movieDragLifetimeCase(image: image, resultDir: resultDir))
            return completed
        }

        private static func documentCases(records: [CaseRecord], image: CGImage, resultDir: URL) async throws
            -> [CaseRecord]
        {
            var completed = records
            try checkpoint("editor-gesture", records: completed, dir: resultDir)
            completed.append(try await editorCase(image: image, resultDir: resultDir))
            try checkpoint("annotate-reuse-foreground", records: completed, dir: resultDir)
            completed.append(try await annotatePresentationCase(image: image, resultDir: resultDir))
            try checkpoint("editor-layout", records: completed, dir: resultDir)
            completed.append(try await editorLayoutCase(image: image, resultDir: resultDir))
            try checkpoint("studio-round-trip", records: completed, dir: resultDir)
            completed.append(try await studioCase(image: image, resultDir: resultDir))
            try checkpoint("independent-studio-export", records: completed, dir: resultDir)
            completed.append(try await independentStudioExportCase(resultDir: resultDir))
            try checkpoint("long-studio-timeline", records: completed, dir: resultDir)
            completed.append(await longStudioTimelineCase())
            return completed
        }

        private static func writeFailure(_ error: any Error, to resultDir: URL) {
            let progress = try? JSONDecoder().decode(
                Result.self, from: Data(contentsOf: resultDir.appendingPathComponent("result.json")))
            let diagnostics = (error as? OCError)?.details ?? [:]
            try? write(
                Result(
                    status: "failed", activeCase: progress?.activeCase,
                    reason: "\(error); \(diagnostics)", cases: progress?.cases ?? []),
                to: resultDir)
        }

        private static func selectionCase(display: DisplaySnapshot, image: CGImage) async -> CaseRecord {
            let model = SelectionModel(
                displays: [display], windows: [], mainHeightPoints: display.frame.height,
                frozenFrames: [display.displayID: image], freezeBadgeVisible: true)
            var confirmed = false
            model.onConfirm = { result, _ in
                if case .area(let rect) = result {
                    confirmed = rect.width == 320 && rect.height == 180
                }
            }
            let controller = SelectionOverlayController(model: model)
            controller.show()
            await settle()
            model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
            model.pointerDragged(to: CGPoint(x: 420, y: 280), in: display)
            await settle()
            model.pointerUp(controlHeld: false)
            controller.dismiss()
            await settle()
            return CaseRecord(
                name: "CAP-01 selection-presentation", passed: confirmed,
                details: "Displayed, updated and dismissed area panels; 320x180-point region confirmed")
        }

        private static func qaoCase(display: DisplaySnapshot, image: CGImage) async throws -> CaseRecord {
            let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
            let model = QAOModel()
            let controller = QAOController(model: model, onAction: { _, _ in }, dragURL: { _ in nil })
            defer {
                controller.hide()
                model.closeAll()
            }
            for index in 0..<4 {
                let name = "Fixture-\(index).png"
                model.insert(
                    QAOItem(
                        kind: .area, thumbnail: NSImage(cgImage: image, size: NSSize(width: 96, height: 54)),
                        fullImage: image, pixelSize: CGSize(width: image.width, height: image.height),
                        byteCount: encoded.byteCount, filename: name,
                        prepared: PreparedImage(encoded: encoded, filename: name), scale: .retina))
                controller.refresh(corner: .bottomRight, displays: [display], activeDisplayID: display.displayID)
                await settle()
            }
            let visible = controller.isVisible
            let initialWidth = controller.anchorView?.frame.width ?? 0
            let collapsedHeight = controller.anchorView?.frame.height ?? 0
            model.expandedOverflow = true
            await settle()
            let expandedHeight = controller.anchorView?.frame.height ?? 0
            controller.refresh(
                corner: .topLeft, displays: [display], activeDisplayID: display.displayID,
                cardWidth: QAOCardSize.compact.panelWidth)
            await settle()
            let compactWidth = controller.anchorView?.frame.width ?? 0
            model.closeAll()
            await settle()
            let hidden = !controller.isVisible
            model.restoreLastClosed()
            controller.refresh(corner: .bottomRight, displays: [display], activeDisplayID: display.displayID)
            await settle()
            return CaseRecord(
                name: "QAO-01/07/08 qao-presentation",
                passed: visible && hidden && controller.isVisible
                    && initialWidth == QAOCardSize.regular.panelWidth
                    && compactWidth == QAOCardSize.compact.panelWidth && expandedHeight > collapsedHeight,
                details: "Widths regular/compact: \(initialWidth)/\(compactWidth); heights collapsed/expanded: "
                    + "\(collapsedHeight)/\(expandedHeight); hidden on close: \(hidden)")
        }

        static func fixtureImage(width: Int = 320, height: Int = 180) throws -> CGImage {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                let color = CGColor(colorSpace: space, components: [0.18, 0.42, 1, 1])
            else {
                throw OCError(code: .captureFailed)
            }
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            guard let image = context.makeImage() else {
                throw OCError(code: .captureFailed)
            }
            return image
        }

        private static func toastCase(display: DisplaySnapshot) async -> CaseRecord {
            let controller = ToastWindowController()
            let corner = QAOCornerPosition(corner: .bottomRight, displayFrame: display.frame)
            controller.show(OCOverlayStrings.saved, near: corner)
            await settle()
            let window = NSApplication.shared.windows.first { $0.isVisible && $0 is NSPanel }
            let size = window?.contentView?.frame.size ?? .zero
            let sized =
                size.width >= OCDesignTokens.Toast.minWidth
                && size.width <= OCDesignTokens.Toast.maxWidth && size.height > 0
            controller.show(OCOverlayStrings.copied, near: corner)
            await settle()
            controller.hide()
            await settle()
            return CaseRecord(
                name: "WF-07 capture-feedback", passed: sized,
                details: "Displayed/replaced save and copy pills; content size \(size.width)x\(size.height) points")
        }

        static func settle() async {
            try? await Task.sleep(for: .milliseconds(400))
        }

        static func checkpoint(_ name: String, records: [CaseRecord], dir: URL) throws {
            try write(Result(status: "running", activeCase: name, reason: nil, cases: records), to: dir)
        }

        private static func write(_ result: Result, to dir: URL) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(result).write(to: dir.appendingPathComponent("result.json"), options: .atomic)
        }
    }
#endif
