import AppKit
import OCBackground
import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// One saved background preset row for the chips UI.
public struct BackgroundPresetRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var style: OCBackground.BackgroundStyle

    public init(id: String, name: String, style: OCBackground.BackgroundStyle) {
        self.id = id
        self.name = name
        self.style = style
    }

    public init?(envelope: PresetEnvelope) {
        guard let payload = BackgroundPresets.decode(envelope) else {
            return nil
        }
        self.init(
            id: "\(envelope.name)-\(envelope.createdAt.timeIntervalSince1970)",
            name: envelope.name, style: payload.style)
    }

    static func rows(from envelopes: [PresetEnvelope]) -> [BackgroundPresetRow] {
        envelopes.compactMap(Self.init)
    }
}

@MainActor
private enum DesignSwatchCache {
    private static var images: [String: Image] = [:]

    static func image(for design: BackgroundDesign) -> Image? {
        if let cached = images[design.id] {
            return cached
        }
        let size = CGSize(
            width: OCDesignTokens.Editor.backgroundSwatchWidth * 2,
            height: OCDesignTokens.Editor.backgroundSwatchHeight * 2)
        let style = BackgroundStyle(fill: .library(designID: design.id), padding: 0)
        guard
            let cgImage = BackgroundRenderer.renderBackgroundLayer(
                canvasSize: size, style: style, colorSpace: nil, bitsPerComponent: 8)
        else {
            return nil
        }
        let nsImage = NSImage(
            cgImage: cgImage,
            size: NSSize(
                width: OCDesignTokens.Editor.backgroundSwatchWidth,
                height: OCDesignTokens.Editor.backgroundSwatchHeight))
        let rendered = Image(nsImage: nsImage)
        images[design.id] = rendered
        return rendered
    }
}

/// Live-rendered design swatch. Small canvases render on demand and the
/// grid reuses the one background renderer, so swatches match output.
struct DesignSwatchView: View {
    var design: BackgroundDesign

    var body: some View {
        ZStack {
            if let image = DesignSwatchCache.image(for: design) {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(
                        width: OCDesignTokens.Editor.backgroundSwatchWidth,
                        height: OCDesignTokens.Editor.backgroundSwatchHeight
                    )
                    .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
            } else {
                RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                    .fill(swatchFill)
                    .frame(
                        width: OCDesignTokens.Editor.backgroundSwatchWidth,
                        height: OCDesignTokens.Editor.backgroundSwatchHeight)
            }
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .strokeBorder(Color.secondary.opacity(0.4))
                .frame(
                    width: OCDesignTokens.Editor.backgroundSwatchWidth,
                    height: OCDesignTokens.Editor.backgroundSwatchHeight)
        }
    }

    private var swatchFill: some ShapeStyle {
        switch design.spec {
        case .solid(let red, let green, let blue):
            return AnyShapeStyle(Color(red: red, green: green, blue: blue))
        case .linear(let stops, _):
            return AnyShapeStyle(
                LinearGradient(
                    colors: stops.map { Color(red: $0.color.red, green: $0.color.green, blue: $0.color.blue) },
                    startPoint: .topLeading, endPoint: .bottomTrailing))
        case .radial(let stops, _, _):
            return AnyShapeStyle(
                RadialGradient(
                    colors: stops.map { Color(red: $0.color.red, green: $0.color.green, blue: $0.color.blue) },
                    center: .center, startRadius: 2, endRadius: 40))
        case .waves(let base, let crest, _, _, _):
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: base.red, green: base.green, blue: base.blue),
                        Color(red: crest.red, green: crest.green, blue: crest.blue),
                    ],
                    startPoint: .top, endPoint: .bottom))
        case .mesh(let corners):
            let colors = corners.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
            return AnyShapeStyle(
                LinearGradient(
                    colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}
