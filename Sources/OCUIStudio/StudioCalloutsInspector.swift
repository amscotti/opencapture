import OCDesign
import OCStudio
import SwiftUI

struct CalloutsInspector: View {
    @Bindable var model: StudioDocumentModel

    private static let colorPresets: [(name: String, color: StudioCalloutColor)] = [
        ("coral", .coral),
        ("blue", .blue),
        ("amber", .amber),
        ("green", .green),
        ("slate", .slate),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            quickAddRow
            calloutsList
            if let selected = selectedCallout {
                Divider()
                calloutEditor(selected)
            }
        }
    }

    private var selectedCallout: StudioCallout? {
        guard let id = model.selectedCalloutID else {
            return model.document.callouts.first
        }
        return model.document.callouts.first { $0.id == id }
    }

    private var quickAddRow: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
            HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                Button {
                    model.addCallout(kind: .text)
                } label: {
                    Label(StudioStrings.calloutsAddText, systemImage: "text.bubble")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)

                Button {
                    model.addCallout(kind: .arrow)
                } label: {
                    Label(StudioStrings.calloutsAddArrow, systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
            }
            HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                Button {
                    model.addCallout(kind: .box)
                } label: {
                    Label(StudioStrings.calloutsAddBox, systemImage: "rectangle.dashed")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)

                Button(StudioStrings.calloutsClear, role: .destructive) {
                    model.clearCallouts()
                }
                .controlSize(.small)
                .disabled(model.document.callouts.isEmpty)
            }
        }
    }

    private var calloutsList: some View {
        Group {
            if model.document.callouts.isEmpty {
                Text(StudioStrings.calloutsEmpty)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
            } else {
                VStack(spacing: 4) {
                    ForEach(model.document.callouts) { callout in
                        calloutRow(callout)
                    }
                }
            }
        }
    }

    private func calloutRow(_ callout: StudioCallout) -> some View {
        let isSelected = selectedCallout?.id == callout.id
        return HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            Image(systemName: symbol(for: callout.kind))
                .foregroundStyle(color(from: callout.color))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(rowTitle(for: callout))
                    .font(OCDesignTokens.Font.caption)
                    .lineLimit(1)
                Text(String(format: "%.1fs – %.1fs", callout.startTime, callout.endTime))
                    .font(OCDesignTokens.Font.readout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                model.selectedCalloutID = callout.id
                model.seek(to: callout.startTime)
            } label: {
                Image(systemName: "arrow.right.to.line")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudioStrings.calloutsJump)
            Button {
                model.removeCallout(id: callout.id)
            } label: {
                Image(systemName: "trash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudioStrings.calloutsDelete)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .fill(
                    isSelected
                        ? OCDesignTokens.Color.accentMuted
                        : OCDesignTokens.Color.windowBackground.opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .stroke(
                    isSelected ? OCDesignTokens.Color.accentPrimary : Color.clear,
                    lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedCalloutID = callout.id
            model.seek(to: callout.startTime)
        }
    }

    private func calloutEditor(_ callout: StudioCallout) -> some View {
        let maxDuration = max(model.timelineDuration, callout.endTime, 1.0)
        return VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Picker(
                StudioStrings.calloutsKind,
                selection: binding(callout, key: "callout-kind-\(callout.id)") { item, value in
                    item.kind = value
                } value: {
                    $0.kind
                }
            ) {
                Text(StudioStrings.calloutsKindText).tag(StudioCalloutKind.text)
                Text(StudioStrings.calloutsKindArrow).tag(StudioCalloutKind.arrow)
                Text(StudioStrings.calloutsKindBox).tag(StudioCalloutKind.box)
            }
            .pickerStyle(.segmented)

            if callout.kind == .text {
                TextField(
                    StudioStrings.calloutsText,
                    text: binding(callout, key: "callout-text-\(callout.id)") { item, value in
                        item.text = value
                    } value: {
                        $0.text
                    },
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
            }

            colorPresetRow(callout)

            StudioSliderRow(
                title: StudioStrings.calloutsStart,
                value: binding(callout, key: "callout-start-\(callout.id)") { item, value in
                    item.startTime = max(value, 0)
                    item.endTime = max(item.endTime, item.startTime)
                } value: {
                    $0.startTime
                },
                range: 0...maxDuration,
                format: { String(format: "%.2fs", $0) })

            StudioSliderRow(
                title: StudioStrings.calloutsEnd,
                value: binding(callout, key: "callout-end-\(callout.id)") { item, value in
                    item.endTime = max(value, item.startTime)
                } value: {
                    $0.endTime
                },
                range: 0...maxDuration,
                format: { String(format: "%.2fs", $0) })

            StudioSliderRow(
                title: StudioStrings.calloutsFade,
                value: binding(callout, key: "callout-fade-\(callout.id)") { item, value in
                    item.fadeDuration = max(value, 0)
                } value: {
                    $0.fadeDuration
                },
                range: 0...1.0,
                format: { String(format: "%.2fs", $0) })

            kindControls(callout)
            geometryControls(callout)
        }
    }

    private func colorPresetRow(_ callout: StudioCallout) -> some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            Text(StudioStrings.calloutsColor)
                .font(OCDesignTokens.Font.body)
            Spacer()
            ForEach(Self.colorPresets, id: \.name) { preset in
                let isPicked = colorsClose(callout.color, preset.color)
                Button {
                    var updated = callout
                    updated.color = preset.color
                    model.updateCallout(updated)
                } label: {
                    Circle()
                        .fill(color(from: preset.color))
                        .frame(width: 18, height: 18)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isPicked ? Color.primary : Color.clear,
                                    lineWidth: 2)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.name)
            }
        }
    }

    @ViewBuilder
    private func kindControls(_ callout: StudioCallout) -> some View {
        switch callout.kind {
        case .text:
            StudioSliderRow(
                title: StudioStrings.calloutsFontSize,
                value: binding(callout, key: "callout-font-\(callout.id)") { item, value in
                    item.fontSize = value
                } value: {
                    $0.fontSize
                },
                range: 12...48,
                format: { String(format: "%.0f pt", $0) })
            StudioSliderRow(
                title: StudioStrings.calloutsFillOpacity,
                value: binding(callout, key: "callout-bg-\(callout.id)") { item, value in
                    item.backgroundOpacity = value
                } value: {
                    $0.backgroundOpacity
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
        case .arrow:
            StudioSliderRow(
                title: StudioStrings.calloutsStrokeWidth,
                value: binding(callout, key: "callout-stroke-\(callout.id)") { item, value in
                    item.strokeWidth = value
                } value: {
                    $0.strokeWidth
                },
                range: 1...16,
                format: { String(format: "%.0f px", $0) })
            StudioToggleRow(
                title: StudioStrings.calloutsCurved,
                isOn: binding(callout, key: nil) { item, value in
                    item.curved = value
                } value: {
                    $0.curved
                })
        case .box:
            StudioSliderRow(
                title: StudioStrings.calloutsStrokeWidth,
                value: binding(callout, key: "callout-stroke-\(callout.id)") { item, value in
                    item.strokeWidth = value
                } value: {
                    $0.strokeWidth
                },
                range: 1...16,
                format: { String(format: "%.0f px", $0) })
            StudioSliderRow(
                title: StudioStrings.calloutsFillOpacity,
                value: binding(callout, key: "callout-bg-\(callout.id)") { item, value in
                    item.backgroundOpacity = value
                } value: {
                    $0.backgroundOpacity
                },
                range: 0...0.6,
                format: { String(format: "%.0f%%", $0 * 100) })
        }
    }

    @ViewBuilder
    private func geometryControls(_ callout: StudioCallout) -> some View {
        switch callout.kind {
        case .text:
            StudioSliderRow(
                title: StudioStrings.calloutsPositionX,
                value: binding(callout, key: "callout-ax-\(callout.id)") {
                    $0.anchorX = $1
                } value: {
                    $0.anchorX
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsPositionY,
                value: binding(callout, key: "callout-ay-\(callout.id)") {
                    $0.anchorY = $1
                } value: {
                    $0.anchorY
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
        case .arrow:
            StudioSliderRow(
                title: StudioStrings.calloutsPositionX,
                value: binding(callout, key: "callout-sx-\(callout.id)") {
                    $0.startX = $1
                } value: {
                    $0.startX
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsPositionY,
                value: binding(callout, key: "callout-sy-\(callout.id)") {
                    $0.startY = $1
                } value: {
                    $0.startY
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsEndX,
                value: binding(callout, key: "callout-ex-\(callout.id)") {
                    $0.endX = $1
                } value: {
                    $0.endX
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsEndY,
                value: binding(callout, key: "callout-ey-\(callout.id)") {
                    $0.endY = $1
                } value: {
                    $0.endY
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
        case .box:
            StudioSliderRow(
                title: StudioStrings.calloutsPositionX,
                value: binding(callout, key: "callout-bx-\(callout.id)") {
                    $0.startX = $1
                } value: {
                    $0.startX
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsPositionY,
                value: binding(callout, key: "callout-by-\(callout.id)") {
                    $0.startY = $1
                } value: {
                    $0.startY
                },
                range: 0...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsWidth,
                value: binding(callout, key: "callout-bw-\(callout.id)") { item, value in
                    item.endX = min(max(item.startX + value, 0), 1)
                } value: {
                    max($0.endX - $0.startX, 0.02)
                },
                range: 0.02...1,
                format: { String(format: "%.0f%%", $0 * 100) })
            StudioSliderRow(
                title: StudioStrings.calloutsHeight,
                value: binding(callout, key: "callout-bh-\(callout.id)") { item, value in
                    item.endY = min(max(item.startY + value, 0), 1)
                } value: {
                    max($0.endY - $0.startY, 0.02)
                },
                range: 0.02...1,
                format: { String(format: "%.0f%%", $0 * 100) })
        }
    }

    private func binding<Value>(
        _ callout: StudioCallout,
        key: String?,
        mutate: @escaping (inout StudioCallout, Value) -> Void,
        value: @escaping (StudioCallout) -> Value
    ) -> Binding<Value> {
        Binding(
            get: { value(callout) },
            set: { newValue in
                var updated = callout
                mutate(&updated, newValue)
                model.updateCallout(updated, coalesceKey: key)
            })
    }

    private func rowTitle(for callout: StudioCallout) -> String {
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

    private func symbol(for kind: StudioCalloutKind) -> String {
        switch kind {
        case .text: return "text.bubble"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle.dashed"
        }
    }

    private func color(from value: StudioCalloutColor) -> Color {
        Color(red: value.red, green: value.green, blue: value.blue)
    }

    private func colorsClose(_ lhs: StudioCalloutColor, _ rhs: StudioCalloutColor) -> Bool {
        abs(lhs.red - rhs.red) < 0.03 && abs(lhs.green - rhs.green) < 0.03
            && abs(lhs.blue - rhs.blue) < 0.03
    }
}
