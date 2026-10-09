import CoreGraphics
import Foundation
import OCCapture
import OCCore

/// Deterministic platform seam: records target/exclusion requests while
/// retaining immutable source images. It never queries a real display.
actor ScriptedCaptureGateway: SCKGateway {
    struct DisplayCall: Sendable, Equatable {
        let id: UInt32
        let excluded: [UInt32]
    }

    private var content: ShareableContentSnapshot
    private let images: [UInt32: CGImage]
    private let windowImage: CGImage?
    private let failure: OCError?
    private let cancelAfterCapture: Bool
    private(set) var contentCalls = 0
    private(set) var displayCalls: [DisplayCall] = []
    private(set) var windowCalls: [UInt32] = []
    private(set) var requestedWindowSize: CGSize?

    init(
        displays: [ShareableDisplay], images: [UInt32: CGImage], windowImage: CGImage? = nil,
        failure: OCError? = nil, cancelAfterCapture: Bool = false
    ) {
        content = ShareableContentSnapshot(displays: displays, windows: [])
        self.images = images
        self.windowImage = windowImage
        self.failure = failure
        self.cancelAfterCapture = cancelAfterCapture
    }

    func shareableContent() async throws -> ShareableContentSnapshot {
        contentCalls += 1
        return content
    }

    func captureDisplay(_ display: ShareableDisplay, excludingWindowIDs: [UInt32]) async throws -> CGImage {
        displayCalls.append(DisplayCall(id: display.displayID, excluded: excludingWindowIDs))
        if let failure { throw failure }
        if cancelAfterCapture { withUnsafeCurrentTask { $0?.cancel() } }
        guard let image = images[display.displayID] else {
            throw OCError(code: .captureTargetGone)
        }
        return image
    }

    func captureWindow(_ window: ShareableWindow, pixelSize: CGSize) async throws -> CGImage {
        windowCalls.append(window.windowID)
        requestedWindowSize = pixelSize
        if let failure { throw failure }
        guard let windowImage else { throw OCError(code: .captureTargetGone) }
        return windowImage
    }
}
