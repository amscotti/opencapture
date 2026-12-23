import AppKit
import OCDesign
import OCStudio
import SwiftUI

/// Studio timeline: ruler, kept segments with trim handles, playhead,
/// and transport. Scrub and segment drags coalesce through the edit
/// stack; trims clamp to neighbor gaps (see `StudioTimeMap`).
public struct StudioTimelineView: View {
    @Bindable var model: StudioDocumentModel
    @AccessibilityFocusState private var playheadFocused: Bool
    /// Anchor for the option-drag range selection (cut range).
    @State private var selectionAnchor: Double?
    /// Initial segment boundary captured at the start of a trim drag
    /// so translations never compound quadratically frame over frame.
    @State private var trimDragOrigin: (key: String, boundary: Double)?

    public init(model: StudioDocumentModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingS) {
            transportRow
            timelineCanvas
        }
        .padding(OCDesignTokens.Geometry.paddingS)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
    }

    // MARK: - Transport

    public nonisolated static let speedPresets: [Double] = [0.25, 0.5, 1.0, 1.5, 2.0, 4.0, 8.0]

    /// Converts a horizontal drag delta (in timeline points) to a
    /// source-time trim delta for a segment with the given playback rate.
    public nonisolated static func trimSourceDelta(
        translationWidth: Double, pointsPerSecond: Double, rate: Double
    ) -> Double {
        guard pointsPerSecond > 0 else {
            return 0
        }
        return (translationWidth / pointsPerSecond) * StudioSegment.clampRate(rate)
    }

    public nonisolated static func formatRate(_ rate: Double) -> String {
        let clamped = StudioSegment.clampRate(rate)
        if clamped == clamped.rounded() {
            return "\(Int(clamped))×"
        }
        let roundedTwo = (clamped * 100).rounded() / 100
        if roundedTwo * 10 == (roundedTwo * 10).rounded() {
            return String(format: "%.1f×", roundedTwo)
        }
        return String(format: "%.2f×", roundedTwo)
    }

    private var transportRow: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            transportButton(
                symbol: "backward.fill", label: StudioStrings.stepBack,
                shortcut: "←",
                action: { model.step(byFrames: -1) })
            playPauseButton
            transportButton(
                symbol: "forward.fill", label: StudioStrings.stepForward,
                shortcut: "→",
                action: { model.step(byFrames: 1) })
            StudioTimeReadout(current: model.playhead, total: model.timelineDuration)
            Spacer()
            activeSegmentSpeedMenu
            Button(StudioStrings.timelineSplit) { model.splitAtPlayhead() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("b", modifiers: .command)
                .help("\(StudioStrings.timelineSplit) (⌘B)")
            Button(StudioStrings.timelineCut) { model.cutSelection() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.selection == nil)
            timelineZoomControls
        }
    }

    private var activeSegment: StudioSegment? {
        if let source = StudioTimeMap.sourceTime(at: model.playhead, segments: model.segments) {
            return model.segments.first { source >= $0.sourceStart && source < $0.sourceEnd }
        }
        return model.segments.last
    }

    @ViewBuilder
    private var activeSegmentSpeedMenu: some View {
        if let segment = activeSegment {
            Menu {
                ForEach(Self.speedPresets, id: \.self) { preset in
                    Button {
                        model.setSegmentRate(id: segment.id, rate: preset)
                    } label: {
                        if abs(segment.rate - preset) < 0.001 {
                            Label(Self.formatRate(preset), systemImage: "checkmark")
                        } else {
                            Text(Self.formatRate(preset))
                        }
                    }
                }
            } label: {
                Text(Self.formatRate(segment.rate))
                    .font(OCDesignTokens.Font.readout)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(StudioStrings.a11ySegmentSpeed)
            .help(StudioStrings.timelineSpeed)
        }
    }

    private var playPauseButton: some View {
        Button {
            model.togglePlay()
        } label: {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.isPlaying ? StudioStrings.pause : StudioStrings.play)
        .keyboardShortcut(.space, modifiers: [])
        .help("\(model.isPlaying ? StudioStrings.pause : StudioStrings.play) (\(StudioStrings.shortcutSpace))")
        .accessibilityFocused($playheadFocused)
    }

    private func transportButton(symbol: String, label: String, shortcut: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help("\(label) (\(shortcut))")
    }

    // MARK: - Canvas

    private var timelineCanvas: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            // Long recordings are wider than the window: the canvas
            // scrolls horizontally and follows the playhead during
            // playback instead of clipping later trim handles out of
            // reach.
            let contentWidth = max(width, model.timelineDuration * model.pointsPerSecond)
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        TimelineRuler(
                            duration: model.timelineDuration, pointsPerSecond: model.pointsPerSecond,
                            width: contentWidth)
                        segmentsLayer(width: contentWidth)
                        if !model.document.callouts.isEmpty {
                            calloutsLayer
                        }
                        selectionOverlay(width: contentWidth, height: proxy.size.height)
                        playheadLine(width: contentWidth, height: proxy.size.height)
                        // The target occupies real layout space: a visual
                        // offset alone does not place a scroll anchor.
                        HStack(spacing: 0) {
                            Color.clear.frame(width: model.playhead * model.pointsPerSecond)
                            Color.clear.frame(width: 1).id("timeline-playhead")
                            Spacer(minLength: 0)
                        }
                        .frame(width: contentWidth, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .frame(width: contentWidth)
                    .contentShape(Rectangle())
                    .gesture(timelineDrag(width: contentWidth))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(StudioStrings.a11yPlayhead)
                }
                .onChange(of: model.isPlaying) { _, playing in
                    if playing {
                        scroll.scrollTo("timeline-playhead", anchor: .center)
                    }
                }
                .onChange(of: model.playhead) { _, _ in
                    guard model.isPlaying else {
                        return
                    }
                    scroll.scrollTo("timeline-playhead", anchor: .center)
                }
            }
        }
        .frame(height: timelineHeight)
    }

    /// Option-drag on the timeline selects a cut range; a plain drag
    /// scrubs (plan §3.5: option is the alternate action).
    private func timelineDrag(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let time = min(
                    max(value.location.x / model.pointsPerSecond, 0), model.timelineDuration)
                if NSEvent.modifierFlags.contains(.option) {
                    let anchor = selectionAnchor ?? time
                    selectionAnchor = anchor
                    model.selectTimelineRange(min(anchor, time)..<max(anchor, time))
                } else {
                    selectionAnchor = nil
                    model.selection = nil
                    model.seek(to: time)
                }
            }
            .onEnded { _ in
                selectionAnchor = nil
            }
    }

    private func selectionOverlay(width: Double, height: Double) -> some View {
        Group {
            if let selection = model.selection {
                let selectionX = selection.lowerBound * model.pointsPerSecond
                let selectionW = max(
                    (selection.upperBound - selection.lowerBound) * model.pointsPerSecond, 2)
                RoundedRectangle(cornerRadius: 2)
                    .fill(OCDesignTokens.Color.accentPrimary.opacity(0.15))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(OCDesignTokens.Color.accentPrimary, lineWidth: 1)
                    )
                    .frame(width: selectionW, height: height - 24)
                    .offset(x: selectionX, y: 22)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func segmentsLayer(width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.segments, id: \.id) { segment in
                segmentBlock(segment, width: width)
            }
        }
        .padding(.top, 20)
    }

    private var timelineHeight: Double {
        let rows = Self.packCalloutLanes(model.document.callouts).rowCount
        return rows == 0 ? 96 : 96 + Double(rows) * 18
    }

    /// Greedy interval packer that assigns overlapping callouts to distinct
    /// horizontal timeline rows so bars and labels never collide.
    nonisolated public static func packCalloutLanes(
        _ callouts: [StudioCallout],
        gap: Double = 0.05
    ) -> (lanes: [UUID: Int], rowCount: Int) {
        let sorted = callouts.sorted { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            if lhs.endTime != rhs.endTime { return lhs.endTime < rhs.endTime }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var rowEnds: [Double] = []
        var lanes: [UUID: Int] = [:]
        for callout in sorted {
            let start = max(callout.startTime, 0)
            let end = max(callout.endTime, start)
            if let existingRow = rowEnds.firstIndex(where: { start >= $0 + gap }) {
                lanes[callout.id] = existingRow
                rowEnds[existingRow] = end
            } else {
                lanes[callout.id] = rowEnds.count
                rowEnds.append(end)
            }
        }
        return (lanes, rowEnds.count)
    }

    private var calloutsLayer: some View {
        let packed = Self.packCalloutLanes(model.document.callouts)
        return ZStack(alignment: .topLeading) {
            ForEach(model.document.callouts) { callout in
                let startX = max(callout.startTime, 0) * model.pointsPerSecond
                let barWidth = max(callout.duration * model.pointsPerSecond, 8)
                let lane = packed.lanes[callout.id] ?? 0
                let isSelected = model.selectedCalloutID == callout.id
                let barColor = Color(
                    red: callout.color.red, green: callout.color.green, blue: callout.color.blue)
                let barLuminance =
                    0.2126 * callout.color.red + 0.7152 * callout.color.green + 0.0722 * callout.color.blue
                let isLightBar = barLuminance > 0.62
                RoundedRectangle(cornerRadius: 3)
                    .fill(barColor.opacity(isSelected ? 0.92 : 0.78))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(
                                isSelected
                                    ? Color.primary
                                    : (isLightBar ? Color.black.opacity(0.28) : barColor.opacity(0.95)),
                                lineWidth: isSelected ? 1.5 : 0.75)
                    )
                    .overlay(alignment: .leading) {
                        if barWidth >= 32 {
                            Text(calloutBarLabel(callout))
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(isLightBar ? Color(white: 0.08) : .white)
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                        }
                    }
                    .frame(width: barWidth, height: 14)
                    .offset(x: startX, y: CGFloat(lane) * 18)
                    .onTapGesture {
                        model.selectedCalloutID = callout.id
                        model.section = .callouts
                        model.seek(to: callout.startTime)
                    }
                    .accessibilityLabel(StudioStrings.a11yCalloutBar)
                    .accessibilityValue(calloutBarLabel(callout))
            }
        }
        .padding(.top, 80)
    }

    private func calloutBarLabel(_ callout: StudioCallout) -> String {
        switch callout.kind {
        case .text:
            let trimmed = callout.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? StudioStrings.calloutsKindText : trimmed
        case .arrow:
            return StudioStrings.calloutsKindArrow
        case .box:
            return StudioStrings.calloutsKindBox
        }
    }

    private func segmentBlock(_ segment: StudioSegment, width: Double) -> some View {
        let start = timelineOffset(of: segment, width: width)
        let blockWidth = max(segment.duration * model.pointsPerSecond, 8)
        let bodyWidth = max(blockWidth - 16, 1)
        let isCustomRate = abs(segment.rate - 1.0) > 0.001
        return HStack(spacing: 0) {
            trimHandle(segment: segment, edge: .start, width: width)
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .fill(OCDesignTokens.Color.accentMuted)
                .overlay {
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                        .stroke(OCDesignTokens.Color.accentPrimary, lineWidth: 1)
                }
                .overlay(alignment: .topTrailing) {
                    if isCustomRate, bodyWidth >= 34 {
                        Text(Self.formatRate(segment.rate))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.thinMaterial)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .padding(4)
                    }
                }
                .frame(width: bodyWidth, height: 56)
                .accessibilityLabel(StudioStrings.a11ySegment)
                .accessibilityValue(isCustomRate ? Self.formatRate(segment.rate) : "")
                .contextMenu {
                    ForEach(Self.speedPresets, id: \.self) { preset in
                        Button(Self.formatRate(preset)) {
                            model.setSegmentRate(id: segment.id, rate: preset)
                        }
                    }
                }
            trimHandle(segment: segment, edge: .end, width: width)
        }
        .offset(x: start)
    }

    private func trimHandle(segment: StudioSegment, edge: StudioTimeMap.TrimEdge, width: Double) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(OCDesignTokens.Color.accentPrimary)
            .frame(width: 8, height: 56)
            // Hit target meets the ≥24pt absolute minimum (§3.3) while
            // the visual handle stays 8pt wide.
            .contentShape(Rectangle().size(width: 24, height: 56))
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let dragKey = "\(segment.id.uuidString)-\(edge == .start ? "start" : "end")"
                        let origin: Double
                        if let existing = trimDragOrigin, existing.key == dragKey {
                            origin = existing.boundary
                        } else {
                            origin = edge == .start ? segment.sourceStart : segment.sourceEnd
                            trimDragOrigin = (dragKey, origin)
                        }
                        let delta = Self.trimSourceDelta(
                            translationWidth: value.translation.width,
                            pointsPerSecond: model.pointsPerSecond,
                            rate: segment.rate)
                        model.trimSegment(
                            id: segment.id, edge: edge, to: origin + delta,
                            coalesceKey: "trim-\(dragKey)")
                    }
                    .onEnded { _ in
                        trimDragOrigin = nil
                    }
            )
            // Keyboard/VoiceOver trim: Tab to a handle, then arrows
            // nudge one frame (handled here, so the window's
            // playhead-step keys stay silent while focused).
            .accessibilityElement()
            .accessibilityLabel(edge == .start ? StudioStrings.a11yTrimStart : StudioStrings.a11yTrimEnd)
            .accessibilityValue(
                StudioTimeReadout.formatTime(
                    edge == .start ? segment.sourceStart : segment.sourceEnd)
            )
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    model.nudgeTrim(id: segment.id, edge: edge, byFrames: 1)
                case .decrement:
                    model.nudgeTrim(id: segment.id, edge: edge, byFrames: -1)
                @unknown default:
                    break
                }
            }
            .focusable()
            .onKeyPress(.leftArrow) {
                model.nudgeTrim(id: segment.id, edge: edge, byFrames: -1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                model.nudgeTrim(id: segment.id, edge: edge, byFrames: 1)
                return .handled
            }
    }

    private func timelineOffset(of segment: StudioSegment, width: Double) -> Double {
        let segments = model.segments
        var offset = 0.0
        for item in segments {
            if item.id == segment.id {
                return offset * model.pointsPerSecond
            }
            offset += item.duration
        }
        return 0
    }

    private func playheadLine(width: Double, height: Double) -> some View {
        let positionX = model.playhead * model.pointsPerSecond
        return Rectangle()
            .fill(OCDesignTokens.Color.accentPrimary)
            .frame(width: 2, height: height)
            .offset(x: positionX)
            .accessibilityHidden(true)
    }
}

/// Time ruler with second ticks and monospaced labels.
struct TimelineRuler: View {
    var duration: Double
    var pointsPerSecond: Double
    var width: Double

    var body: some View {
        Canvas { context, size in
            let step = tickStep()
            var second = 0.0
            while second <= duration + 0.001 {
                let tickX = second * pointsPerSecond
                if tickX <= size.width {
                    let line = Path { path in
                        path.move(to: CGPoint(x: tickX, y: 8))
                        path.addLine(to: CGPoint(x: tickX, y: 18))
                    }
                    context.stroke(line, with: .color(.secondary), lineWidth: 1)
                    context.draw(
                        Text(label(for: second, step: step))
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary),
                        at: CGPoint(x: tickX + 3, y: 9), anchor: .leading)
                }
                second += step
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }

    private func tickStep() -> Double {
        let target = 80.0 / pointsPerSecond
        let steps = [0.5, 1.0, 2.0, 5.0, 10.0, 30.0, 60.0, 300.0]
        return steps.first { $0 >= target } ?? 300
    }

    private func label(for second: Double, step: Double) -> String {
        let totalTenths = Int((second * 10).rounded())
        let minutes = totalTenths / 600
        let remainingTenths = totalTenths % 600
        if step < 1.0 {
            let wholeSeconds = remainingTenths / 10
            let tenths = remainingTenths % 10
            return String(format: "%02d:%02d.%d", minutes, wholeSeconds, tenths)
        }
        return String(format: "%02d:%02d", minutes, remainingTenths / 10)
    }
}

extension StudioTimelineView {
    private var timelineZoomControls: some View {
        HStack(spacing: 0) {
            Button {
                model.pointsPerSecond = min(model.pointsPerSecond * 1.25, 400)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .frame(
                        width: OCDesignTokens.Geometry.hitTargetMinimum,
                        height: OCDesignTokens.Geometry.hitTargetMinimum)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudioStrings.timelineZoomIn)
            Button {
                model.pointsPerSecond = max(model.pointsPerSecond / 1.25, 5)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .frame(
                        width: OCDesignTokens.Geometry.hitTargetMinimum,
                        height: OCDesignTokens.Geometry.hitTargetMinimum)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudioStrings.timelineZoomOut)
        }
    }
}
