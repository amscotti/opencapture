import CoreGraphics
import Foundation

/// Classified source color profile. Captures preserve the actual source
/// profile; this classification only drives the single-output choice for
/// spanning selections and the sRGB-conversion export option.
public enum OCColorProfile: String, Sendable, Hashable, Equatable, Codable {
    case sRGB
    case displayP3
    /// Any other profile, identified by its color-space name when known.
    case other
}

/// Pure color-policy decisions shared by capture and export.
public enum OCColorPolicy {
    /// Classifies a color space. Unknown and nil inputs report `.other`
    /// so callers fall back to explicit handling instead of guessing.
    public static func classify(_ space: CGColorSpace?) -> OCColorProfile {
        guard let space, let name = space.name as String? else {
            return .other
        }
        if name == (CGColorSpace.sRGB as String) {
            return .sRGB
        }
        if name == (CGColorSpace.displayP3 as String) {
            return .displayP3
        }
        return .other
    }

    /// Single output profile for a spanning selection (D-07): Display-P3
    /// when any contributing source is wide-gamut, otherwise sRGB. The
    /// choice preserves the widest source gamut without inventing colors
    /// for the narrower contributors.
    public static func selectSpanningOutput(sources: [CGColorSpace?]) -> OCColorProfile {
        let profiles = sources.map(classify)
        if profiles.contains(.displayP3) {
            return .displayP3
        }
        if !profiles.isEmpty, profiles.allSatisfy({ $0 == .sRGB }) {
            return .sRGB
        }
        return profiles.first(where: { $0 != .other }) ?? .sRGB
    }

    /// Concrete output color space for a classified profile.
    public static func outputSpace(for profile: OCColorProfile) -> CGColorSpace? {
        switch profile {
        case .sRGB:
            return CGColorSpace(name: CGColorSpace.sRGB)
        case .displayP3:
            return CGColorSpace(name: CGColorSpace.displayP3)
        case .other:
            return nil
        }
    }
}
