import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// Scrolling-capture setup: direction, manual/automatic mode, speed.
/// Defaults come from the stored snapshot; the view edits a copy and
/// the session reads it once on Start.
@Observable @MainActor
public final class ScrollSetupModel {
    public var direction: ScrollDirection
    public var mode: ScrollCaptureMode
    public var speed: Double

    public init(snapshot: OCSettingsSnapshot) {
        self.direction = snapshot.scrollDirection
        self.mode = snapshot.scrollMode
        self.speed = min(max(snapshot.scrollSpeed, 0.5), 4)
    }

    public var canStart: Bool {
        speed >= 0.5 && speed <= 4
    }
}

public struct ScrollSetupView: View {
    @Bindable var model: ScrollSetupModel
    public var onStart: () -> Void
    public var onCancel: () -> Void

    public init(model: ScrollSetupModel, onStart: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.model = model
        self.onStart = onStart
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(OCOverlayStrings.scrollSetupTitle)
                .font(OCDesignTokens.Font.headline)
            Picker(OCOverlayStrings.scrollDirection, selection: $model.direction) {
                Text(OCOverlayStrings.scrollVertical).tag(ScrollDirection.vertical)
                Text(OCOverlayStrings.scrollHorizontal).tag(ScrollDirection.horizontal)
            }
            .pickerStyle(.segmented)
            Picker(OCOverlayStrings.scrollMode, selection: $model.mode) {
                Text(OCOverlayStrings.scrollManual).tag(ScrollCaptureMode.manual)
                Text(OCOverlayStrings.scrollAutomatic).tag(ScrollCaptureMode.automatic)
            }
            .pickerStyle(.segmented)
            HStack {
                Text(OCOverlayStrings.scrollSpeed)
                Stepper(value: $model.speed, in: 0.5...4, step: 0.5) {
                    Text(String(format: "%.1fx", model.speed))
                }
            }
            Text(OCOverlayStrings.scrollSetupHint)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button(OCOverlayStrings.scrollCancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(OCOverlayStrings.scrollStart, action: onStart)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(width: 320)
    }
}
