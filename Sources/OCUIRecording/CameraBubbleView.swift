import CoreGraphics
import OCCore
import OCDesign
import SwiftUI

/// Live camera bubble preview (REC-06): renders the latest camera
/// frame in the chosen shape, mirrored like the export, and
/// draggable to a new corner. Drags report incremental translation
/// so the app can move the monitor and journal its frame; hovering
/// reveals the fullscreen affordance.
public struct CameraBubbleView: View {
    @Bindable public var model: CameraBubbleModel
    @State private var hovering = false
    @State private var previousTranslation: CGSize = .zero

    public init(model: CameraBubbleModel) {
        self.model = model
    }

    public var body: some View {
        GeometryReader { _ in
            bubbleContent
                .frame(width: model.size, height: bubbleHeight)
                .overlay(alignment: .topTrailing) { fullscreenButton }
        }
        .frame(width: model.size, height: bubbleHeight)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(OCRecordingStrings.bubbleLabel)
    }

    @ViewBuilder
    private var bubbleContent: some View {
        let rendered = bubble.scaleEffect(x: model.mirrored ? -1 : 1, y: 1)
        if model.usesHostWindowDrag {
            rendered
        } else {
            rendered.gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { value in
                        let delta = CGVector(
                            dx: value.translation.width - previousTranslation.width,
                            dy: value.translation.height - previousTranslation.height)
                        previousTranslation = value.translation
                        model.drag(by: delta)
                    }
                    .onEnded { _ in
                        previousTranslation = .zero
                    }
            )
        }
    }

    private var bubbleHeight: Double {
        switch model.shape {
        case .circle, .square:
            return model.size
        case .rectangle:
            return model.size * 9 / 16
        }
    }

    /// Hover fullscreen affordance. Opacity (not presence) hides it
    /// so keyboard and VoiceOver users keep the same path.
    private var fullscreenButton: some View {
        Button(
            action: { model.toggleFullscreen() },
            label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
        )
        .buttonStyle(.plain)
        .padding(OCDesignTokens.Geometry.paddingXS)
        .background(.thinMaterial, in: Circle())
        .help(OCRecordingStrings.hudCameraFullscreen)
        .accessibilityLabel(OCRecordingStrings.hudCameraFullscreen)
        .opacity(hovering ? 1 : 0)
        .padding(OCDesignTokens.Geometry.paddingXS)
    }

    @ViewBuilder
    private var bubble: some View {
        if let frame = model.frame {
            Image(decorative: frame, scale: 1, orientation: .up)
                .resizable()
                .scaledToFill()
                .clipShape(bubbleShape)
                .overlay(bubbleShape.stroke(.white.opacity(0.6), lineWidth: 2))
                .shadow(radius: 8)
        } else {
            bubbleShape
                .fill(.quaternary)
                .overlay(
                    Image(systemName: "video.fill")
                        .foregroundStyle(.secondary))
        }
    }

    private var bubbleShape: AnyShape {
        switch model.shape {
        case .circle:
            AnyShape(Circle())
        case .square, .rectangle:
            AnyShape(
                RoundedRectangle(
                    cornerRadius: OCDesignTokens.Geometry.radiusM, style: .continuous))
        }
    }
}

/// Type-erased shape for bubble clipping.
public struct AnyShape: Shape {
    private var pathBuilder: @Sendable (CGRect) -> Path

    public init<S: Shape>(_ shape: S) {
        let shape = shape
        pathBuilder = { rect in shape.path(in: rect) }
    }

    public func path(in rect: CGRect) -> Path {
        pathBuilder(rect)
    }
}
