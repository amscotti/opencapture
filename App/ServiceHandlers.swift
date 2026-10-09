import AppKit
import Foundation
import OCCore
import OCPlatform

/// Services-menu provider (IO-05): Annotate Image and Pin Image actions
/// for image files and TIFF data from other apps. This is an in-process
/// Services entry, not a Share-menu extension. Callbacks run on the
/// main thread; the app validates and routes through its import/pin
/// paths.
final class ServiceProvider: NSObject {
    var onAnnotateURLs: (([URL]) -> Void)?
    var onPinURLs: (([URL]) -> Void)?
    var onAnnotateTIFF: ((Data) -> Void)?
    var onPinTIFF: ((Data) -> Void)?

    @objc func annotateService(
        _ pboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        _ = userData
        handle(pboard, files: onAnnotateURLs, tiff: onAnnotateTIFF, error: error)
    }

    @objc func pinService(
        _ pboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        _ = userData
        handle(pboard, files: onPinURLs, tiff: onPinTIFF, error: error)
    }

    private func handle(
        _ pboard: NSPasteboard,
        files: (([URL]) -> Void)?, tiff: ((Data) -> Void)?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        if let objects = pboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        {
            let valid = ServicesPayload.validateFiles(objects)
            if !valid.isEmpty {
                files?(valid)
                return
            }
        }
        if let data = pboard.data(forType: .tiff), let valid = ServicesPayload.validateTIFF(data) {
            tiff?(valid)
            return
        }
        error.pointee = "No supported image was provided." as NSString
    }
}
