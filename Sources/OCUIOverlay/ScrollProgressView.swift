import OCDesign
import SwiftUI

/// Live progress for an in-flight scrolling capture. The session
/// updates frames and length; Stop ends capture and stitches what is
/// held, Finish stops scrolling and stitches now. Both leave the
/// captured prefix deliverable — stopping never discards frames.
@Observable @MainActor
public final class ScrollProgressModel {
    public var frames: Int = 0
    public var lengthPixels: Int = 0
    /// The capture passed the configured "unusually large" warning
    /// threshold (CAP-04); shown once, never reset mid-run.
    public var warned = false
    public var stopRequested = false
    public var finishRequested = false
    /// Manual mode only: the session shows the capture button and
    /// grabs one frame per press.
    public var showsCaptureButton = false
    public var captureRequested = false

    public init() {}

    public func requestStop() {
        stopRequested = true
    }

    public func requestFinish() {
        finishRequested = true
    }

    public func requestCapture() {
        captureRequested = true
    }

    public func takeCaptureRequest() -> Bool {
        let pending = captureRequested
        captureRequested = false
        return pending
    }
}

public struct ScrollProgressView: View {
    @Bindable var model: ScrollProgressModel

    public init(model: ScrollProgressModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Text(OCOverlayStrings.scrollProgressTitle)
                .font(OCDesignTokens.Font.headline)
            Text(
                String(
                    format: OCOverlayStrings.scrollProgressDetail,
                    model.frames, model.lengthPixels)
            )
            .font(OCDesignTokens.Font.body)
            .monospacedDigit()
            if model.warned {
                // State, not decoration: the capture passed the
                // configured warning length (CAP-04) and keeps going —
                // icon plus text, never color alone.
                Label(OCOverlayStrings.scrollLengthWarning, systemImage: "exclamationmark.triangle.fill")
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(OCDesignTokens.Color.warningOrange)
                    .accessibilityLabel(OCOverlayStrings.scrollLengthWarning)
            }
            HStack {
                Button(OCOverlayStrings.scrollStop) {
                    model.requestStop()
                }
                .keyboardShortcut(.cancelAction)
                if model.showsCaptureButton {
                    Button(OCOverlayStrings.scrollCaptureFrame) {
                        model.requestCapture()
                    }
                    .keyboardShortcut(" ", modifiers: [])
                }
                Button(OCOverlayStrings.scrollFinish) {
                    model.requestFinish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .background(HUDBackground())
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusL))
        .ocShadow(OCDesignTokens.Shadow.toolbar)
    }
}
