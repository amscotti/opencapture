import AVFoundation

extension AVAssetWriter {
    /// Safe one-line error summary (domain + code only).
    var errorSummary: String {
        guard let error = error as NSError? else {
            return "unknown"
        }
        return "\(error.domain):\(error.code)"
    }
}
