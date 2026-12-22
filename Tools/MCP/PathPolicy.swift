import Foundation
import OCCore
import OCRecording

/// Local path, URL, extension, symlink, and allowlist validator mirroring
/// `URLCommandParser.localFile` conventions without touching the network.
public struct PathPolicy: Sendable {
    public let allowedWriteRoots: [String]
    public let allowedReadRoots: [String]

    public static let imageExtensions: Set<String> = SupportedMediaTypes.imageExtensions
    public static let movieExtensions: Set<String> = SupportedMediaTypes.movieExtensions
    public static let projectExtension: String = SupportedMediaTypes.projectExtension
    public static let bundleExtension: String = SourceBundleLayout.bundleExtension

    public static let imageOrProjectExtensions: Set<String> = imageExtensions.union([projectExtension])
    public static let movieOrBundleExtensions: Set<String> = movieExtensions.union([bundleExtension])
    public static let allOpenableExtensions: Set<String> =
        imageExtensions.union(movieExtensions).union([projectExtension, bundleExtension])

    public init(config: MCPConfig) {
        allowedWriteRoots = config.allowedWriteDirs.map {
            Self.canonicalizeExistingPath($0.path)
        }
        allowedReadRoots = config.effectiveReadDirs.map {
            Self.canonicalizeExistingPath($0.path)
        }
    }

    public func validateReadURL(
        _ raw: String, parameter: String, allowedExtensions: Set<String>, requireExists: Bool = true
    ) throws -> URL {
        let url = try resolveLocalFile(raw, parameter: parameter, allowedExtensions: allowedExtensions)
        guard Self.isContained(url.path, within: allowedReadRoots) else {
            throw MCPProtocolError.invalidParams("\(parameter) is outside allowed read directories")
        }
        if requireExists, !FileManager.default.fileExists(atPath: url.path) {
            throw OCError(code: .fileNotFound, details: ["parameter": parameter])
        }
        return url
    }

    public func validateWriteURL(
        _ raw: String, parameter: String, allowedExtensions: Set<String>, overwrite: Bool
    ) throws -> URL {
        let url = try resolveLocalFile(raw, parameter: parameter, allowedExtensions: allowedExtensions)
        guard Self.isContained(url.path, within: allowedWriteRoots) else {
            throw MCPProtocolError.invalidParams("\(parameter) is outside allowed --allowed-dir roots")
        }
        if !overwrite, FileManager.default.fileExists(atPath: url.path) {
            throw MCPProtocolError.invalidParams("\(parameter) already exists (pass overwrite: true to replace)")
        }
        return url
    }

    /// Parses and validates a local file string without enforcing allowlist roots.
    public func resolveLocalFile(
        _ raw: String, parameter: String, allowedExtensions: Set<String>
    ) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MCPProtocolError.invalidParams("\(parameter) must not be empty")
        }
        let candidate: URL
        if trimmed.contains("://") {
            guard let parsed = URL(string: trimmed), parsed.scheme?.lowercased() == "file" else {
                throw MCPProtocolError.invalidParams("\(parameter) refuses remote URLs")
            }
            if let host = parsed.host, !host.isEmpty {
                throw MCPProtocolError.invalidParams("\(parameter) refuses host-bearing file:// URLs")
            }
            candidate = parsed
        } else {
            guard trimmed.hasPrefix("/") else {
                throw MCPProtocolError.invalidParams("\(parameter) requires an absolute local path")
            }
            candidate = URL(fileURLWithPath: trimmed)
        }
        let standardized = candidate.standardizedFileURL
        guard standardized.path.hasPrefix("/") else {
            throw MCPProtocolError.invalidParams("\(parameter) requires an absolute local path")
        }
        let resolvedPath = Self.canonicalizePotentiallyMissingPath(standardized.path)
        let resolvedURL = URL(fileURLWithPath: resolvedPath)
        let ext = resolvedURL.pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else {
            let display = ext.isEmpty ? "(none)" : ext
            throw MCPProtocolError.invalidParams("\(parameter) has unsupported extension: \(display)")
        }
        return resolvedURL
    }

    /// Resolves symlinks for an existing path.
    static func canonicalizeExistingPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Resolves symlinks even when the target (or trailing components) do not exist yet,
    /// so parent-directory symlink escapes cannot bypass containment checks.
    static func canonicalizePotentiallyMissingPath(_ path: String) -> String {
        let fileManager = FileManager.default
        let standardized = URL(fileURLWithPath: path).standardizedFileURL
        if fileManager.fileExists(atPath: standardized.path) {
            return standardized.resolvingSymlinksInPath().path
        }
        var current = standardized
        var missing: [String] = []
        while current.path != "/", !fileManager.fileExists(atPath: current.path) {
            missing.append(current.lastPathComponent)
            current = current.deletingLastPathComponent()
        }
        var resolved = current.resolvingSymlinksInPath()
        for component in missing.reversed() {
            resolved = resolved.appendingPathComponent(component)
        }
        return resolved.standardizedFileURL.path
    }

    private static func isContained(_ path: String, within roots: [String]) -> Bool {
        roots.contains { root in
            let normalizedRoot =
                root == "/" ? "/" : root.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
            if normalizedRoot == "/" {
                return path.hasPrefix("/")
            }
            return path == normalizedRoot || path.hasPrefix(normalizedRoot + "/")
        }
    }
}
