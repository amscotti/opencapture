#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCCapture
    import OCCore
    import OCExport
    import OCPlatform
    import OCScroll

    /// Permissioned, bundle-launched automatic scroll over an original
    /// native fixture. Uses live SCK pixels and the production wheel adapter.
    enum ScrollSmoke {
        static let argument = "--scroll-smoke"

        struct Result: Codable {
            let status: String
            let reason: String?
            let screenPermission: String
            let accessibilityPermission: String
            let frames: Int?
            let width: Int?
            let height: Int?
            let viewportHeight: Int?
            let scrollOffset: Double?
        }

        static func run(resultDir: URL) async -> Int32 {
            let backend = SystemPermissionBackend()
            let screen = backend.query(.screenRecording)
            var accessibility = backend.query(.accessibility)
            if accessibility != .granted,
                ProcessInfo.processInfo.environment["OC_REQUEST_SCROLL_PERMISSION"] == "1"
            {
                accessibility = await backend.request(.accessibility)
            }
            guard screen == .granted, accessibility == .granted else {
                write(
                    Result(
                        status: "blocked",
                        reason: "live automatic scroll requires screen capture and event-post access",
                        screenPermission: screen.rawValue, accessibilityPermission: accessibility.rawValue,
                        frames: nil, width: nil, height: nil, viewportHeight: nil, scrollOffset: nil), to: resultDir)
                return 2
            }
            do {
                let result = try await captureFixture(resultDir: resultDir)
                write(result, to: resultDir)
                return result.status == "passed" ? 0 : 1
            } catch {
                let details = (error as? OCError)?.details ?? [:]
                write(
                    Result(
                        status: "failed", reason: "\(error); \(details)", screenPermission: screen.rawValue,
                        accessibilityPermission: accessibility.rawValue, frames: nil, width: nil,
                        height: nil, viewportHeight: nil, scrollOffset: nil), to: resultDir)
                return 1
            }
        }

        private static func captureFixture(resultDir: URL) async throws -> Result {
            let (window, scroll) = makeFixture()
            defer { window.orderOut(nil) }
            await WorkflowSmoke.settle()
            let region = window.convertToScreen(scroll.contentView.convert(scroll.contentView.bounds, to: nil))
            let displays = NSScreenDisplayProvider().currentSnapshots()
            guard let primary = displays.first(where: { $0.isMain }) ?? displays.first else {
                throw OCError(code: .displayUnavailable)
            }
            let coordinator = CaptureCoordinator(capture: CaptureService(gateway: LiveSCKGateway()))
            coordinator.begin(snapshots: displays, mainHeight: primary.frame.height)
            let trace = ScrollFrameTrace(directory: resultDir)
            let source = RegionFrameSource { @MainActor in
                let frame = try await coordinator.grabAreaLive(
                    rectAppKit: region, options: CaptureOptions(), excludingWindowIDs: []
                ).image
                try trace.record(frame)
                return frame
            }
            let initial = try await source.captureFrame()
            let scale = Double(initial.height) / region.height
            let step = max(initial.height / 3, 1)
            let session = ScrollSession(
                configuration: ScrollSession.Configuration(axis: .vertical, stepPixels: step), frameSource: source)
            let target = OCGeometry.appKitToQuartz(region, mainHeightPoints: primary.frame.height)
            let result = try await session.runAutomatic(
                driver: WheelScrollDriver(poster: LiveScrollWheelPoster(), scale: scale),
                at: CGPoint(x: target.midX, y: target.midY))
            let offset = Double(scroll.contentView.bounds.minY)
            let passed = result.frameCount >= 3 && result.image.height >= initial.height * 2 && offset > 300
            let encoded = try ImageEncoder.encode(result.image, format: .png, quality: 1)
            try FileManager.default.createDirectory(at: resultDir, withIntermediateDirectories: true)
            try encoded.data.write(to: resultDir.appendingPathComponent("native-scrolling-fixture.png"))
            return Result(
                status: passed ? "passed" : "failed", reason: passed ? nil : "scroll did not gather advancing content",
                screenPermission: "granted", accessibilityPermission: "granted", frames: result.frameCount,
                width: result.image.width, height: result.image.height, viewportHeight: initial.height,
                scrollOffset: offset)
        }

        private static func makeFixture() -> (NSWindow, NSScrollView) {
            let window = NSWindow(
                contentRect: NSRect(x: 100, y: 140, width: 420, height: 320),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
            scroll.documentView = ScrollFixtureDocument(frame: NSRect(x: 0, y: 0, width: 420, height: 1600))
            scroll.hasVerticalScroller = false
            window.contentView = scroll
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return (window, scroll)
        }

        private static func write(_ result: Result, to directory: URL) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(result).write(to: directory.appendingPathComponent("result.json"), options: .atomic)
            } catch { FileHandle.standardError.write(Data("scroll fixture result write failed\n".utf8)) }
        }
    }

    private final class ScrollFrameTrace {
        let directory: URL
        private var count = 0

        init(directory: URL) { self.directory = directory }

        func record(_ image: CGImage) throws {
            count += 1
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try ImageEncoder.encode(image, format: .png, quality: 1).data
            try data.write(to: directory.appendingPathComponent("frame-\(count).png"))
        }
    }

    private final class ScrollFixtureDocument: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            for row in 0..<50 {
                let rect = NSRect(x: 0, y: CGFloat(row * 32), width: 420, height: 32)
                guard dirtyRect.intersects(rect) else { continue }
                NSColor(
                    calibratedRed: CGFloat((row * 73 + 31) % 211) / 255,
                    green: CGFloat((row * 97 + 47) % 211) / 255,
                    blue: CGFloat((row * 131 + 19) % 211) / 255, alpha: 1
                ).setFill()
                rect.fill()
                ("Row \(row)" as NSString).draw(
                    at: NSPoint(x: CGFloat(20 + (row * 17) % 160), y: CGFloat(row * 32 + 8)),
                    withAttributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .semibold),
                        .foregroundColor: NSColor.white,
                    ])
            }
        }
    }
#endif
