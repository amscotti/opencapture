import AppKit
import Foundation
import SwiftUI

/// Public access to this module's resource bundle (String Catalogs, assets).
public enum OCDesignBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Design tokens. Feature UI consumes these values; one-off colors, spacings,
/// or durations in feature code are a defect. Document content (annotation
/// colors, user-selected sizes, backgrounds) is user data, not tokens.
public enum OCDesignTokens {
    /// Brand and state colors. `accentPrimary` is our own blue in the
    /// near-royal family, finalized at branding time.
    public enum Color {
        public static let accentPrimaryHex = "#2E6BFF"
        public static let canvasDarkHex = "#1E1F22"
        public static let canvasLightHex = "#F2F3F5"

        public static let accentPrimary = swiftUIColor(hex: accentPrimaryHex)
        /// Muted accent: 20% in light appearances, 28% in dark. A dynamic
        /// provider so one token serves both appearances.
        public static let accentMuted: SwiftUI.Color = {
            let rgba = OCHexColor.parse(accentPrimaryHex) ?? OCHexColor.RGBA(red: 1, green: 0, blue: 1)
            let base = NSColor(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: 1)
            return SwiftUI.Color(
                nsColor: NSColor(name: nil) { appearance in
                    let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    return base.withAlphaComponent(dark ? 0.28 : 0.2)
                })
        }()
        public static let canvasDark = swiftUIColor(hex: canvasDarkHex)
        public static let canvasLight = swiftUIColor(hex: canvasLightHex)
        public static let windowBackground = SwiftUI.Color(nsColor: .windowBackgroundColor)
        public static let recordingRed: SwiftUI.Color = .red
        public static let successGreen: SwiftUI.Color = .green
        public static let warningOrange: SwiftUI.Color = .orange
        public static let errorRed: SwiftUI.Color = .red
        /// Capture selection dimming. Configurable 30–60% in settings;
        /// views read the opacity through `overlayDimColor(opacity:)`,
        /// never inline. `overlayDimOpacity` is the default.
        public static let overlayDimOpacity = 0.45
        public static let overlayDimOpacityMin = 0.30
        public static let overlayDimOpacityMax = 0.60
        public static let overlayDim = SwiftUI.Color.black.opacity(overlayDimOpacity)

        /// Selection dimming at a settings-driven opacity, clamped to
        /// the configurable range.
        public static func overlayDimColor(opacity: Double) -> SwiftUI.Color {
            SwiftUI.Color.black.opacity(min(max(opacity, overlayDimOpacityMin), overlayDimOpacityMax))
        }

        /// Numeric readout chip background: fixed dark scrim in both eras.
        public static let readoutChip = SwiftUI.Color.black.opacity(0.75)
        /// Resize-handle fill, paired with `Shadow.soft`.
        public static let handleFill = SwiftUI.Color.white.opacity(0.95)

        public static func swiftUIColor(hex: String) -> SwiftUI.Color {
            let rgba = OCHexColor.parse(hex) ?? OCHexColor.RGBA(red: 1, green: 0, blue: 1)
            return SwiftUI.Color(red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
        }
    }

    /// Type scale. Semantic system styles honor the user's text-size setting.
    public enum Font {
        public static let body: SwiftUI.Font = .body
        public static let callout: SwiftUI.Font = .callout
        public static let caption: SwiftUI.Font = .caption
        public static let headline: SwiftUI.Font = .headline
        public static let title: SwiftUI.Font = .title3
        public static let editorTool: SwiftUI.Font = .system(size: 18, weight: .medium)
        public static let editorAction: SwiftUI.Font = .system(size: 16, weight: .medium)
        /// Numeric readouts: dimensions, coordinates, timecodes, counters.
        public static let readout: SwiftUI.Font = .system(size: 11, weight: .semibold).monospacedDigit()
        /// Shutter-countdown numeral.
        public static let countdown: SwiftUI.Font = .system(size: 72, weight: .thin).monospacedDigit()
    }

    /// Spacing grid (4pt base) and corner radii.
    public enum Geometry {
        public static let grid: Double = 4
        public static let paddingXS: Double = 4
        public static let paddingS: Double = 8
        public static let paddingM: Double = 12
        public static let paddingL: Double = 16
        public static let radiusS: Double = 6
        public static let radiusM: Double = 10
        public static let radiusL: Double = 14
        public static let hitTarget: Double = 28
        public static let hitTargetMinimum: Double = 24
    }

    /// Confirmation-pill bounds. The AppKit presenter uses intrinsic
    /// content sizing; these bounds belong to the SwiftUI content rather
    /// than competing window constraints.
    public enum Toast {
        public static let minWidth: Double = 160
        public static let maxWidth: Double = 420
    }

    /// Capture-card thumbnail geometry. Compact layouts shrink the width
    /// to keep every action's hit target intact.
    public enum QAO {
        public static let thumbnailWidth: Double = 96
        public static let thumbnailHeight: Double = 64
    }

    /// Motion durations in seconds. Reduce Motion replaces slides with
    /// crossfades; call sites branch through the helpers below.
    public enum Motion {
        public static let instant: Double = 0.1
        public static let overlay: Double = 0.14
        public static let card: Double = 0.2
        public static let panel: Double = 0.18
        /// QAO slide+fade spring.
        public static let cardSpring: SwiftUI.Animation = .spring(response: 0.3, dampingFraction: 0.8)

        /// Card animation honoring Reduce Motion: a plain crossfade
        /// when set, the card spring otherwise.
        public static func cardAnimation(reduceMotion: Bool) -> SwiftUI.Animation {
            reduceMotion ? .easeOut(duration: card) : cardSpring
        }

        /// Slide+fade transition honoring Reduce Motion: opacity-only
        /// when set, sliding from the edge otherwise.
        public static func slideTransition(edge: SwiftUI.Edge, reduceMotion: Bool) -> SwiftUI.AnyTransition {
            reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
        }
    }

    /// One shadow spec: blur radius, offset, and black opacity.
    public struct ShadowSpec: Sendable, Equatable {
        public let radius: Double
        public let offsetX: Double
        public let offsetY: Double
        public let opacity: Double

        public init(radius: Double, offsetX: Double, offsetY: Double, opacity: Double) {
            self.radius = radius
            self.offsetX = offsetX
            self.offsetY = offsetY
            self.opacity = opacity
        }
    }

    /// Elevation: black shadows; only the alpha varies per token.
    public enum Shadow {
        /// QAO card elevation: a tight direct shadow plus soft ambient lift.
        public static let qaCardDirect = ShadowSpec(radius: 20, offsetX: 0, offsetY: 2, opacity: 0.12)
        public static let qaCardAmbient = ShadowSpec(radius: 30, offsetX: 0, offsetY: 10, opacity: 0.08)
        /// Small floating handles, pills, and controls.
        public static let soft = ShadowSpec(radius: 4, offsetX: 0, offsetY: 1, opacity: 0.16)
        /// Floating toolbars.
        public static let toolbar = ShadowSpec(radius: 14, offsetX: 0, offsetY: 2, opacity: 0.15)
    }

    /// Selection rectangle borders, specified in physical pixels and
    /// converted by display scale at the call site.
    public enum SelectionBorder {
        public static let outerPhysicalPixels = 2.0
        public static let innerPhysicalPixels = 1.0

        /// Physical pixels to points on a display scale. Degenerate
        /// scales resolve to 1x rather than dividing by zero.
        public static func points(physicalPixels: Double, scale: Double) -> Double {
            physicalPixels / max(scale, 1)
        }
    }

    /// Editor chrome and canvas: bounded controls, transparency checker,
    /// selection rings, alignment guides, and handles. Content colors (annotation
    /// strokes, user backgrounds) stay user data, never tokens.
    public enum Editor {
        /// Bounded chrome keeps flexible dividers and forms from sharing
        /// the canvas's available space.
        public static let toolbarHeight: Double = 64
        public static let toolbarSeparatorHeight: Double = 40
        public static let sidebarWidth: Double = 256
        public static let toolSpacing: Double = 2
        public static let paletteColumns: Int = 4
        public static let backgroundGalleryHeight: Double = 192
        public static let backgroundSwatchWidth: Double = 56
        public static let backgroundSwatchHeight: Double = 40
        public static let numericFieldWidth: Double = 64
        public static let checkerLightHex = "#FFFFFF"
        public static let checkerDarkHex = "#C9CCD1"
        public static let checkerCell: Double = 12
        public static let checkerLight = Color.swiftUIColor(hex: checkerLightHex)
        public static let checkerDark = Color.swiftUIColor(hex: checkerDarkHex)
        /// 1px accent selection ring + corner handles on selected objects.
        public static let selectionRing = Color.accentPrimary
        public static let selectionRingWidth: Double = 1
        public static let handleSize: Double = 10
        /// Accent alignment guides shown during move/resize snaps.
        public static let guide = Color.accentPrimary
        public static let guideWidth: Double = 1
        /// Snap threshold in screen points.
        public static let snapThreshold: Double = 4
        /// Minimum on-screen object size for handle hit testing.
        public static let handleHitSlop: Double = 6
    }
}

extension View {
    /// Applies one shadow token spec.
    public func ocShadow(_ spec: OCDesignTokens.ShadowSpec) -> some View {
        shadow(
            color: .black.opacity(spec.opacity), radius: spec.radius,
            x: spec.offsetX, y: spec.offsetY)
    }

    /// Applies the two-layer QAO card elevation.
    public func ocShadowQACard() -> some View {
        ocShadow(OCDesignTokens.Shadow.qaCardDirect)
            .ocShadow(OCDesignTokens.Shadow.qaCardAmbient)
    }
}
