import OCDesign
import SwiftUI

/// Elapsed-time formatting for the recording HUD.
public enum RecordingHUDFormat {
    /// Formats seconds as `M:SS` or `H:MM:SS`.
    public static func elapsed(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}

/// One horizontal audio meter.
public struct RecordingMeterView: View {
    public var label: String
    public var level: Double
    public var isClipping: Bool
    public var isMuted: Bool

    public init(label: String, level: Double, isClipping: Bool = false, isMuted: Bool = false) {
        self.label = label
        self.level = level
        self.isClipping = isClipping
        self.isMuted = isMuted
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            Text(label)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(isClipping ? OCDesignTokens.Color.errorRed : OCDesignTokens.Color.successGreen)
                        .frame(width: proxy.size.width * min(max(level, 0), 1))
                }
            }
            .frame(width: 64, height: 6)
            if isMuted {
                Text(OCRecordingStrings.hudMuted)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(OCDesignTokens.Color.warningOrange)
            } else if isClipping {
                Text(OCRecordingStrings.hudClipping)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(OCDesignTokens.Color.errorRed)
            }
        }
        .opacity(isMuted ? 0.6 : 1)
    }
}

/// Floating recording controls (REC-11): status, elapsed time,
/// pause/resume/stop/discard, mic mute with meters, camera
/// toggles, and the latest key chord. The app positions this
/// pill per `RecordingHUDPosition` and excludes it from capture.
public struct RecordingHUDView: View {
    @Bindable public var model: RecordingHUDModel

    public init(model: RecordingHUDModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            statusIndicator
            Text(RecordingHUDFormat.elapsed(model.elapsedSeconds))
                .font(OCDesignTokens.Font.readout)
            if model.phase == .paused {
                Text(OCRecordingStrings.hudPaused)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(OCDesignTokens.Color.warningOrange)
            } else if model.phase == .finalizing {
                if let progress = model.finalizeProgress {
                    Text("\(OCRecordingStrings.hudFinalizing) \(Int(progress * 100))%")
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(OCRecordingStrings.hudFinalizing)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider().frame(height: 16)
            if model.showsPause {
                Button(
                    action: { model.pause() },
                    label: {
                        Image(systemName: "pause.fill")
                    }
                )
                .help(OCRecordingStrings.hudPause)
                .accessibilityLabel(OCRecordingStrings.hudPause)
            }
            if model.showsResume {
                Button(
                    action: { model.resume() },
                    label: {
                        Image(systemName: "play.fill")
                    }
                )
                .help(OCRecordingStrings.hudResume)
                .accessibilityLabel(OCRecordingStrings.hudResume)
            }
            Button(
                action: { model.stop() },
                label: {
                    Image(systemName: "stop.fill")
                }
            )
            .help(OCRecordingStrings.hudStop)
            .accessibilityLabel(OCRecordingStrings.hudStop)
            .disabled(model.isBusy)
            Button(
                action: { model.discard() },
                label: {
                    Image(systemName: "trash")
                }
            )
            .help(OCRecordingStrings.hudDiscard)
            .accessibilityLabel(OCRecordingStrings.hudDiscard)
            .disabled(model.isBusy)
            if model.showsMicMeter {
                Divider().frame(height: 16)
                Button(
                    action: { model.toggleMicMute() },
                    label: {
                        Image(systemName: model.isMicMuted ? "mic.slash.fill" : "mic.fill")
                    }
                )
                .help(model.isMicMuted ? OCRecordingStrings.hudUnmute : OCRecordingStrings.hudMute)
                .accessibilityLabel(model.isMicMuted ? OCRecordingStrings.hudUnmute : OCRecordingStrings.hudMute)
                RecordingMeterView(
                    label: OCRecordingStrings.hudMic,
                    level: model.micLevel,
                    isClipping: model.isMicClipping,
                    isMuted: model.isMicMuted)
            }
            if model.showsSystemMeter {
                if !model.showsMicMeter {
                    Divider().frame(height: 16)
                }
                RecordingMeterView(
                    label: OCRecordingStrings.hudSystem,
                    level: model.systemLevel)
            }
            if model.isCameraVisible {
                Divider().frame(height: 16)
                Button(
                    action: { model.toggleCamera() },
                    label: {
                        Image(systemName: "video.fill")
                    }
                )
                .help(OCRecordingStrings.hudCamera)
                .accessibilityLabel(OCRecordingStrings.hudCamera)
                Button(
                    action: { model.toggleCameraFullscreen() },
                    label: {
                        Image(
                            systemName: model.isCameraFullscreen
                                ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                )
                .help(OCRecordingStrings.hudCameraFullscreen)
                .accessibilityLabel(OCRecordingStrings.hudCameraFullscreen)
            }
            if let chord = model.latestChord {
                Divider().frame(height: 16)
                Text(chord)
                    .font(OCDesignTokens.Font.readout)
                    .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
                    .padding(.vertical, 2)
                    .background(OCDesignTokens.Color.readoutChip)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
        .background {
            OCMaterialBackground(
                material: .popover, cornerRadius: OCDesignTokens.Geometry.radiusL)
        }
    }

    /// Recording state is never color alone (§3.7): the active state
    /// pairs the dot with a shape change and the REC label; paused and
    /// finalizing keep their text states.
    private var statusIndicator: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            if model.phase == .recording {
                RoundedRectangle(cornerRadius: 2)
                    .fill(OCDesignTokens.Color.recordingRed)
                    .frame(width: 10, height: 10)
                Text(OCRecordingStrings.hudRecordingBadge)
                    .font(OCDesignTokens.Font.caption.weight(.semibold))
                    .foregroundStyle(OCDesignTokens.Color.recordingRed)
                    .accessibilityLabel(OCRecordingStrings.hudRecordingState)
            } else {
                Circle()
                    .fill(OCDesignTokens.Color.warningOrange)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Recording countdown: big remaining-seconds readout plus Cancel.
public struct RecordingCountdownView: View {
    @Bindable public var model: RecordingCountdownModel

    public init(model: RecordingCountdownModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingM) {
            Text("\(model.secondsRemaining)")
                .font(OCDesignTokens.Font.countdown)
                .accessibilityLabel(
                    String(
                        format: OCRecordingStrings.countdownLabel,
                        model.secondsRemaining))
            Button(OCRecordingStrings.countdownCancel) {
                model.cancel()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .background {
            OCMaterialBackground(
                material: .popover, cornerRadius: OCDesignTokens.Geometry.radiusL)
        }
    }
}
