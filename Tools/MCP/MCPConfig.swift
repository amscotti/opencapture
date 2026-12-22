import Foundation
import OCPlatform

/// CLI configuration for `opencapture-mcp`. Every privileged or sensitive
/// capability defaults to off and requires an explicit launch flag.
public struct MCPConfig: Sendable, Equatable {
    public var allowedWriteDirs: [URL]
    public var allowedReadDirs: [URL]
    public var historyRoot: URL
    public var allowHistory: Bool
    public var allowCapture: Bool
    public var allowOpenApp: Bool

    public init(
        allowedWriteDirs: [URL] = [],
        allowedReadDirs: [URL] = [],
        historyRoot: URL = OCPaths.default().history,
        allowHistory: Bool = false,
        allowCapture: Bool = false,
        allowOpenApp: Bool = false
    ) {
        self.allowedWriteDirs = allowedWriteDirs
        self.allowedReadDirs = allowedReadDirs
        self.historyRoot = historyRoot
        self.allowHistory = allowHistory
        self.allowCapture = allowCapture
        self.allowOpenApp = allowOpenApp
    }

    /// All readable directories: extra read roots plus every write root.
    public var effectiveReadDirs: [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        for url in allowedReadDirs + allowedWriteDirs {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            if seen.insert(path).inserted {
                result.append(URL(fileURLWithPath: path, isDirectory: true))
            }
        }
        return result
    }

    public enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
        case unknownFlag(String)
        case missingValue(String)
        case relativeDirectory(flag: String, value: String)

        public var description: String {
            switch self {
            case .unknownFlag(let flag):
                return "Unknown flag: \(flag)"
            case .missingValue(let flag):
                return "Missing value for flag: \(flag)"
            case .relativeDirectory(let flag, let value):
                return "\(flag) requires an absolute local path, got: \(value)"
            }
        }
    }

    /// Parses process arguments (excluding argv[0]).
    public static func parse(arguments: [String], historyRoot: URL = OCPaths.default().history) throws -> MCPConfig {
        var config = MCPConfig(historyRoot: historyRoot)
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--allowed-dir":
                guard index + 1 < arguments.count else {
                    throw ParseError.missingValue(arg)
                }
                index += 1
                config.allowedWriteDirs.append(try canonicalDirectory(arguments[index], flag: arg))
            case "--allow-read-dir":
                guard index + 1 < arguments.count else {
                    throw ParseError.missingValue(arg)
                }
                index += 1
                config.allowedReadDirs.append(try canonicalDirectory(arguments[index], flag: arg))
            case "--allow-history":
                config.allowHistory = true
            case "--allow-capture":
                config.allowCapture = true
            case "--allow-open-app":
                config.allowOpenApp = true
            default:
                throw ParseError.unknownFlag(arg)
            }
            index += 1
        }
        return config
    }

    private static func canonicalDirectory(_ raw: String, flag: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            throw ParseError.relativeDirectory(flag: flag, value: raw)
        }
        let resolved = URL(fileURLWithPath: trimmed).standardizedFileURL.resolvingSymlinksInPath()
        return URL(fileURLWithPath: resolved.path, isDirectory: true)
    }

    public static let usage = """
        Usage: opencapture-mcp [options]
          --allowed-dir <abs-path>     Allow read/write access inside directory (repeatable)
          --allow-read-dir <abs-path>  Allow read-only access inside directory (repeatable)
          --allow-history              Enable read-only history_list / history_report tools
          --allow-capture              Enable capture_display / capture_region (uses caller TCC)
          --allow-open-app             Enable fire-and-forget open_in_app URL handoff
        """
}
