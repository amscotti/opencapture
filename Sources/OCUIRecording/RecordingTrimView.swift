import OCDesign
import SwiftUI

/// Trim panel state: the source duration, the selected range, and the
/// trim run's progress. The app drives the trim through `onTrim` and
/// pushes progress back; the view only renders. `cancelRequested`
/// feeds the trimmer's cancellation flag.
@Observable @MainActor
public final class TrimPanelModel {
    /// Full-range tolerance: ranges within this of the edges import
    /// without a re-encode.
    public static let fullRangeEpsilon = 0.05

    public let filename: String
    public let durationSeconds: Double
    /// True when the panel imports an external file (primary action
    /// reads Import); false when trimming an existing card (Trim).
    public let isImport: Bool

    public var startSeconds: Double
    public var endSeconds: Double
    public private(set) var isTrimming = false
    public private(set) var progress: Double = 0
    public private(set) var cancelRequested = false

    public var onTrim: ((Double, Double) -> Void)?
    public var onCancel: (() -> Void)?

    public init(filename: String, durationSeconds: Double, isImport: Bool) {
        self.filename = filename
        self.durationSeconds = max(durationSeconds, 0)
        self.isImport = isImport
        startSeconds = 0
        endSeconds = max(durationSeconds, 0)
    }

    /// Clamps the range into the duration with start strictly before
    /// end. Sliders call this on change so the trimmer never sees an
    /// inverted or empty range.
    public func clampRange() {
        startSeconds = min(max(startSeconds, 0), durationSeconds)
        endSeconds = min(max(endSeconds, 0), durationSeconds)
        if endSeconds - startSeconds < Self.fullRangeEpsilon, durationSeconds > 0 {
            if startSeconds + Self.fullRangeEpsilon <= durationSeconds {
                endSeconds = startSeconds + Self.fullRangeEpsilon
            } else {
                startSeconds = max(endSeconds - Self.fullRangeEpsilon, 0)
            }
        }
    }

    /// True when the range covers the whole file: no re-encode needed.
    public var isFullRange: Bool {
        startSeconds <= Self.fullRangeEpsilon
            && endSeconds >= durationSeconds - Self.fullRangeEpsilon
    }

    public var primaryLabel: String {
        isImport ? OCRecordingStrings.trimImport : OCRecordingStrings.trimApply
    }

    public func trim() {
        clampRange()
        onTrim?(startSeconds, endSeconds)
    }

    public func cancel() {
        if isTrimming {
            cancelRequested = true
        }
        onCancel?()
    }

    public func setTrimming(_ trimming: Bool) {
        isTrimming = trimming
        if trimming {
            cancelRequested = false
            progress = 0
        }
    }

    public func setProgress(_ value: Double) {
        progress = min(max(value, 0), 1)
    }
}

/// Trims a movie or an imported file: start/end sliders over the
/// measured duration, a Trim/Import primary action, and progress with
/// cancel while the trim runs.
public struct TrimView: View {
    @Bindable var model: TrimPanelModel

    public init(model: TrimPanelModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(model.filename)
                .font(OCDesignTokens.Font.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(
                String(
                    format: OCRecordingStrings.trimDuration,
                    RecordingHUDFormat.elapsed(model.durationSeconds))
            )
            .font(OCDesignTokens.Font.caption)
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
                Text(trimLabel)
                    .font(OCDesignTokens.Font.caption)
                    .monospacedDigit()
                Slider(
                    value: $model.startSeconds, in: 0...max(model.durationSeconds, 0.01),
                    label: { Text(OCRecordingStrings.trimStart) },
                    onEditingChanged: { _ in model.clampRange() }
                )
                .disabled(model.isTrimming)
                Slider(
                    value: $model.endSeconds, in: 0...max(model.durationSeconds, 0.01),
                    label: { Text(OCRecordingStrings.trimEnd) },
                    onEditingChanged: { _ in model.clampRange() }
                )
                .disabled(model.isTrimming)
            }
            if model.isTrimming {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
            }
            HStack {
                Spacer()
                Button(OCRecordingStrings.trimCancel) {
                    model.cancel()
                }
                .keyboardShortcut(.cancelAction)
                Button(model.primaryLabel) {
                    model.trim()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isTrimming)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(width: 380)
    }

    private var trimLabel: String {
        String(
            format: OCRecordingStrings.trimRange,
            RecordingHUDFormat.elapsed(model.startSeconds),
            RecordingHUDFormat.elapsed(model.endSeconds))
    }
}
