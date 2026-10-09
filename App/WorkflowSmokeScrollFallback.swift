#if DEBUG
    import CoreGraphics
    import Foundation
    import OCCore
    import OCPlatform
    import OCScroll
    import OCSettings
    import OCUIOverlay

    private struct WorkflowUnavailableScrollDriver: ScrollDriver {
        func scrollStep(axis: ScrollAxis, pixels: Int, at point: CGPoint) async throws {
            throw OCError(code: .scrollDriverUnavailable)
        }
    }

    private actor WorkflowManualFrames: ScrollFrameSource {
        let frames: [CGImage]
        private(set) var count = 0
        init(_ frames: [CGImage]) { self.frames = frames }
        func captureFrame() async throws -> CGImage {
            let frame = frames[min(count, frames.count - 1)]
            count += 1
            return frame
        }
    }

    extension WorkflowSmoke {
        static func scrollFallbackCase(resultDir: URL) async throws -> CaseRecord {
            let frames = try manualScrollFixtureFrames()
            let source = WorkflowManualFrames(frames)
            let scroll = ScrollSession(configuration: .init(axis: .vertical), frameSource: source)
            let controller = SessionController(
                settings: SettingsStore(backend: InMemorySettingsBackend()),
                permissions: PermissionService(backend: WorkflowPermissionBackend()),
                files: JournaledFileStore(root: resultDir.appendingPathComponent("manual-fallback-files")))
            let progress = ScrollProgressModel()
            let task = Task { @MainActor in
                try await controller.runAutomaticScrollOrDegrade(
                    session: scroll, driver: WorkflowUnavailableScrollDriver(), progress: progress, at: .zero)
            }
            let manual = await wait { progress.showsCaptureButton && progress.frames == 1 }
            let beforePress = await source.count
            progress.requestCapture()
            let advanced = await wait { progress.frames == 2 }
            progress.finishRequested = true
            let result = try await task.value
            controller.toast.hide()
            return CaseRecord(
                name: "CAP-04 optional-access-manual-fallback",
                passed: manual && beforePress == 1 && advanced && result.frameCount == 2 && result.image.height == 160,
                details:
                    "manual=\(manual), initial grabs=\(beforePress), advanced=\(advanced), frames=\(result.frameCount), height=\(result.image.height)"
            )
        }

        private static func manualScrollFixtureFrames() throws -> [CGImage] {
            let width = 64
            let height = 160
            var bytes = Data(repeating: 255, count: width * height * 4)
            for row in 0..<height {
                for column in 0..<width {
                    let index = (row * width + column) * 4
                    bytes[index] = UInt8((row * 73 + column * 5) % 256)
                    bytes[index + 1] = UInt8((row * 17 + column * 3) % 256)
                    bytes[index + 2] = UInt8((row * 31 + column) % 256)
                }
            }
            guard let provider = CGDataProvider(data: bytes as CFData),
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let page = CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                let first = page.cropping(to: CGRect(x: 0, y: 0, width: width, height: 128)),
                let second = page.cropping(to: CGRect(x: 0, y: 32, width: width, height: 128))
            else { throw OCError(code: .internalInvariant, details: ["case": "manual-fallback-frame"]) }
            return [first, second]
        }
    }
#endif
