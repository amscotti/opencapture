import OCDesign
import SwiftUI

/// Shutter countdown: shows the remaining seconds and offers Cancel.
/// The session drives `tick()` once per second; reaching zero means
/// fire now. Ticking past zero is a no-op so a late tick after Cancel
/// cannot fire a capture the user dismissed.
@Observable @MainActor
public final class CountdownModel {
    public private(set) var secondsRemaining: Int = 0
    public private(set) var isRunning = false
    public private(set) var isFinished = false
    public private(set) var isCancelled = false

    public init() {}

    public func start(seconds: Int) {
        secondsRemaining = max(seconds, 0)
        isRunning = seconds > 0
        isFinished = seconds <= 0
        isCancelled = false
    }

    public func tick() {
        guard isRunning, !isCancelled else {
            return
        }
        secondsRemaining -= 1
        if secondsRemaining <= 0 {
            secondsRemaining = 0
            isRunning = false
            isFinished = true
        }
    }

    public func cancel() {
        isRunning = false
        isCancelled = true
    }
}

public struct CountdownView: View {
    @Bindable var model: CountdownModel

    public init(model: CountdownModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingM) {
            Text("\(model.secondsRemaining)")
                .font(OCDesignTokens.Font.countdown)
                .accessibilityLabel(
                    String(
                        format: OCOverlayStrings.countdownLabel,
                        model.secondsRemaining))
            Button(OCOverlayStrings.countdownCancel) {
                model.cancel()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .background(HUDBackground())
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusL))
        .ocShadow(OCDesignTokens.Shadow.toolbar)
    }
}
