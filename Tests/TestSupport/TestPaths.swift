import Foundation

/// Unique scratch directory under the system temp folder. Callers remove it
/// when done; paths never escape the temp root.
public func makeTemporaryTestDirectory(prefix: String = "OpenCaptureTest") throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

public func removeTemporaryTestDirectory(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
}
