import CoreGraphics
import Foundation
import OCAnnotation
import OCCapture
import OCCore
import OCPlatform
import OCUIEditor

/// Capture-backed eyedropper sampling for the annotation editor.
/// Resolves the live display layout on every sample (no stale frames),
/// captures only the display containing the point, and converts the
/// sRGB pixel into an annotation color. Screen Recording permission
/// applies; denial surfaces as the standard capture error.
struct AppScreenSampler: ScreenColorSampling {
    let sampler: ScreenPixelSampler
    let displays: any DisplayProvider

    func sample(atScreenPoint point: CGPoint) async throws -> AnnotationColor {
        let snapshots = displays.currentSnapshots()
        guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
            throw OCError(code: .displayUnavailable)
        }
        let frames = snapshots.map(\.geometryFrame)
        let sampled = try await sampler.sample(
            at: point, displays: frames, mainHeightPoints: main.frame.height)
        return AnnotationColor(red: sampled.red, green: sampled.green, blue: sampled.blue)
    }
}
