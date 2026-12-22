import AppKit
import CoreGraphics
import OCDesign
import SwiftUI

/// Studio preview canvas: the current proxy frame on the canvas
/// token background with safe-area guides. Dark-first with full
/// light support through the canvas tokens.
public struct StudioPreviewView: View {
    var image: CGImage?
    var isStale: Bool
    var showGuides: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(image: CGImage?, isStale: Bool, showGuides: Bool = false) {
        self.image = image
        self.isStale = isStale
        self.showGuides = showGuides
    }

    public var body: some View {
        ZStack {
            canvasBackground
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .opacity(isStale ? 0.6 : 1)
                    .accessibilityLabel(accessibilityPreviewLabel)
                    .overlay {
                        if showGuides {
                            GeometryReader { proxy in
                                SafeAreaGuides(size: proxy.size)
                            }
                        }
                    }
            } else {
                ProgressView()
                    .accessibilityLabel(accessibilityLoadingLabel)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
    }

    private var canvasBackground: some View {
        (colorScheme == .dark ? OCDesignTokens.Color.canvasDark : OCDesignTokens.Color.canvasLight)
    }

    private var accessibilityPreviewLabel: String {
        StudioStrings.a11yPreview
    }

    private var accessibilityLoadingLabel: String {
        StudioStrings.a11yLoading
    }
}

/// Center safe-area guides (thirds) over the preview canvas.
struct SafeAreaGuides: View {
    var size: CGSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Path { path in
            for fraction in [1.0 / 3.0, 2.0 / 3.0] {
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
            }
        }
        // White-on-near-white is invisible in light mode; the guide
        // color adapts so the guides read in both appearances.
        .stroke(
            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.18),
            lineWidth: 1
        )
        .accessibilityHidden(true)
    }
}

/// Monospaced current/total time readout (`00:06 / 00:12` style).
public struct StudioTimeReadout: View {
    var current: Double
    var total: Double

    public init(current: Double, total: Double) {
        self.current = current
        self.total = total
    }

    public var body: some View {
        let showTenths = total > 0 && total < 10
        let currentText = Self.formatTime(current, includeTenths: showTenths)
        let totalText = Self.formatTime(total, includeTenths: showTenths)
        Text("\(currentText) / \(totalText)")
            .font(OCDesignTokens.Font.readout)
            .foregroundStyle(.secondary)
            .accessibilityLabel(
                String(format: StudioStrings.a11yPlaybackPosition, currentText, totalText))
    }

    /// `mm:ss` (or `mm:ss.t` for sub-10s clips) readout shared by the
    /// transport label and the trim-handle accessibility values.
    nonisolated static func formatTime(_ time: Double, includeTenths: Bool = false) -> String {
        let clamped = max(time, 0)
        if includeTenths {
            let totalTenths = Int((clamped * 10).rounded())
            let minutes = totalTenths / 600
            let remaining = totalTenths % 600
            return String(format: "%02d:%02d.%d", minutes, remaining / 10, remaining % 10)
        }
        let minutes = Int(clamped / 60)
        let seconds = Int(clamped.truncatingRemainder(dividingBy: 60))
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
