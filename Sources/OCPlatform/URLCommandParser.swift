import Foundation
import OCCore

/// Local `opencapture://` command parser (WF-09). Pure: validates
/// scheme, command, parameters, units, and ranges, and accepts only
/// local file inputs. Busy/disabled verdicts belong to the dispatcher.
public enum URLCommandParser {
    public static let minScrollSpeed = 0.5
    public static let maxScrollSpeed = 4.0

    /// Parses one incoming URL. `settingsPanes` is the live pane set
    /// (injected because this module never imports the settings engine).
    public static func parse(_ url: URL, settingsPanes: Set<String>) -> Result<URLCommand, URLCommandError> {
        guard let scheme = url.scheme?.lowercased(), scheme == URLCommandScheme.scheme else {
            return .failure(.unsupportedScheme(url.scheme ?? ""))
        }
        guard let host = url.host()?.lowercased(), !host.isEmpty else {
            return .failure(.missingCommand)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = components?.queryItems ?? []
        do {
            let params = try singleParameters(items)
            return .success(try dispatch(host: host, params: params, panes: settingsPanes))
        } catch let error as URLCommandError {
            return .failure(error)
        } catch {
            return .failure(.invalidValue(parameter: "url", expected: "valid command URL"))
        }
    }

    private static func dispatch(
        host: String, params: [String: String], panes: Set<String>
    ) throws -> URLCommand {
        switch host {
        case "capture":
            return try parseCapture(params)
        case "aio":
            try rejectUnknown(params, allowed: [], command: host)
            return .allInOne
        case "annotate":
            return try parseAnnotate(params)
        case "pin":
            return try parsePin(params)
        case "ocr":
            return try parseOCR(params)
        default:
            return try dispatchLibrary(host: host, params: params, panes: panes)
        }
    }

    private static func dispatchLibrary(
        host: String, params: [String: String], panes: Set<String>
    ) throws -> URLCommand {
        switch host {
        case "scroll":
            return try parseScroll(params)
        case "history":
            return try parseHistory(params)
        case "desktop":
            return try parseDesktop(params)
        case "settings":
            return try parseSettings(params, panes: panes)
        case "record":
            return try parseRecord(params)
        default:
            throw URLCommandError.unknownCommand(host)
        }
    }
}

extension URLCommandParser {
    // MARK: - Commands

    fileprivate static func parseCapture(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(
            params, allowed: ["mode", "copy", "save", "x", "y", "width", "height", "display"],
            command: "capture")
        let mode: URLCommand.CaptureMode? =
            try params["mode"].map { try enumValue($0, parameter: "mode") }
        let region = try parseRegion(params)
        if region != nil, mode != nil, mode != .area {
            throw URLCommandError.invalidValue(parameter: "mode", expected: "area when x/y/width/height are set")
        }
        let display = try params["display"].map { try nonNegativeInt($0, parameter: "display") }
        if display != nil, mode != nil, mode != .display {
            throw URLCommandError.invalidValue(parameter: "mode", expected: "display when display is set")
        }
        if region != nil, display != nil {
            throw URLCommandError.invalidValue(parameter: "display", expected: "region or display, not both")
        }
        return .capture(
            mode: mode,
            copy: try params["copy"].map { try boolValue($0, parameter: "copy") },
            save: try params["save"].map { try boolValue($0, parameter: "save") },
            region: region,
            display: display)
    }

    fileprivate static func parseAnnotate(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["file", "clipboard"], command: "annotate")
        let clipboard = try params["clipboard"].map { try boolValue($0, parameter: "clipboard") } ?? false
        let file = try params["file"].map {
            try localFile(
                $0, parameter: "file",
                allowed: SupportedMediaTypes.imageExtensions.union([SupportedMediaTypes.projectExtension]))
        }
        guard file != nil || clipboard else {
            throw URLCommandError.invalidValue(parameter: "file", expected: "file path or clipboard=true")
        }
        guard file == nil || !clipboard else {
            throw URLCommandError.invalidValue(parameter: "clipboard", expected: "file or clipboard, not both")
        }
        return .annotate(file: file, clipboard: clipboard)
    }

    fileprivate static func parsePin(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["file"], command: "pin")
        guard let raw = params["file"] else {
            throw URLCommandError.invalidValue(parameter: "file", expected: "absolute image path")
        }
        return .pin(file: try localFile(raw, parameter: "file", allowed: SupportedMediaTypes.imageExtensions))
    }

    fileprivate static func parseOCR(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["source", "file"], command: "ocr")
        let source = (params["source"] ?? "selection").lowercased()
        switch source {
        case "selection":
            guard params["file"] == nil else {
                throw URLCommandError.invalidValue(parameter: "file", expected: "absent with source=selection")
            }
            return .ocr(source: .selection)
        case "clipboard":
            guard params["file"] == nil else {
                throw URLCommandError.invalidValue(parameter: "file", expected: "absent with source=clipboard")
            }
            return .ocr(source: .clipboard)
        case "file":
            guard let raw = params["file"] else {
                throw URLCommandError.invalidValue(parameter: "file", expected: "absolute image path")
            }
            return .ocr(
                source: .file(try localFile(raw, parameter: "file", allowed: SupportedMediaTypes.imageExtensions)))
        default:
            throw URLCommandError.invalidValue(parameter: "source", expected: "selection, file, or clipboard")
        }
    }

    fileprivate static func parseScroll(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["mode", "direction", "speed"], command: "scroll")
        let mode: URLCommand.ScrollMode? =
            try params["mode"].map { try enumValue($0, parameter: "mode") }
        let direction: URLCommand.ScrollDirection? =
            try params["direction"].map { try enumValue($0, parameter: "direction") }
        let speed = try params["speed"].map { try scrollSpeed($0) }
        return .scroll(mode: mode, direction: direction, speed: speed)
    }

    fileprivate static func parseHistory(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["action", "id"], command: "history")
        let action = (params["action"] ?? "open").lowercased()
        switch action {
        case "open":
            guard params["id"] == nil else {
                throw URLCommandError.invalidValue(parameter: "id", expected: "absent with action=open")
            }
            return .history(action: .open)
        case "restore":
            guard let raw = params["id"], let id = UUID(uuidString: raw) else {
                throw URLCommandError.invalidValue(parameter: "id", expected: "history entry UUID")
            }
            return .history(action: .restore(id: id))
        default:
            throw URLCommandError.invalidValue(parameter: "action", expected: "open or restore")
        }
    }

    fileprivate static func parseDesktop(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["enabled"], command: "desktop")
        guard let raw = params["enabled"] else {
            throw URLCommandError.invalidValue(parameter: "enabled", expected: "true or false")
        }
        return .desktop(enabled: try boolValue(raw, parameter: "enabled"))
    }

    fileprivate static func parseSettings(_ params: [String: String], panes: Set<String>) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["pane"], command: "settings")
        guard let pane = params["pane"] else {
            return .settings(pane: nil)
        }
        guard panes.contains(pane) else {
            throw URLCommandError.invalidValue(parameter: "pane", expected: "known settings pane")
        }
        return .settings(pane: pane)
    }

    fileprivate static func parseRecord(_ params: [String: String]) throws -> URLCommand {
        try rejectUnknown(params, allowed: ["mode", "gif"], command: "record")
        let mode: URLCommand.CaptureMode? =
            try params["mode"].map { try enumValue($0, parameter: "mode") }
        let gif = try params["gif"].map { try boolValue($0, parameter: "gif") } ?? false
        return .record(mode: mode, gif: gif)
    }

    // MARK: - Values

    fileprivate static func singleParameters(_ items: [URLQueryItem]) throws -> [String: String] {
        var params: [String: String] = [:]
        for item in items {
            if params[item.name] != nil {
                throw URLCommandError.duplicateParameter(item.name)
            }
            params[item.name] = item.value ?? ""
        }
        return params
    }

    fileprivate static func rejectUnknown(
        _ params: [String: String], allowed: Set<String>, command: String
    ) throws {
        for name in params.keys.sorted() where !allowed.contains(name) {
            throw URLCommandError.unknownParameter(command: command, parameter: name)
        }
    }

    fileprivate static func enumValue<T: RawRepresentable>(
        _ raw: String, parameter: String
    ) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: raw.lowercased()) else {
            throw URLCommandError.invalidValue(parameter: parameter, expected: "supported \(parameter)")
        }
        return value
    }

    fileprivate static func boolValue(_ raw: String, parameter: String) throws -> Bool {
        switch raw.lowercased() {
        case "true", "1", "yes": return true
        case "false", "0", "no": return false
        default:
            throw URLCommandError.invalidValue(parameter: parameter, expected: "true or false")
        }
    }

    fileprivate static func signedInt(_ raw: String, parameter: String) throws -> Int {
        guard let value = Int(raw) else {
            throw URLCommandError.invalidValue(parameter: parameter, expected: "integer")
        }
        return value
    }

    fileprivate static func nonNegativeInt(_ raw: String, parameter: String) throws -> Int {
        guard let value = Int(raw), value >= 0 else {
            throw URLCommandError.invalidValue(parameter: parameter, expected: "integer >= 0")
        }
        return value
    }

    fileprivate static func parseRegion(_ params: [String: String]) throws -> URLCommand.Region? {
        let names = ["x", "y", "width", "height"]
        let present = names.filter { params[$0] != nil }
        guard !present.isEmpty else {
            return nil
        }
        guard present.count == names.count else {
            throw URLCommandError.invalidValue(
                parameter: "region", expected: "x, y, width, and height together")
        }
        let minX = try signedInt(params["x"] ?? "", parameter: "x")
        let minY = try signedInt(params["y"] ?? "", parameter: "y")
        let width = try nonNegativeInt(params["width"] ?? "", parameter: "width")
        let height = try nonNegativeInt(params["height"] ?? "", parameter: "height")
        guard width >= 1, height >= 1 else {
            throw URLCommandError.invalidValue(parameter: "region", expected: "width and height >= 1")
        }
        return URLCommand.Region(minX: minX, minY: minY, width: width, height: height)
    }

    fileprivate static func scrollSpeed(_ raw: String) throws -> Double {
        guard let value = Double(raw), value >= minScrollSpeed, value <= maxScrollSpeed else {
            throw URLCommandError.invalidValue(
                parameter: "speed", expected: "\(minScrollSpeed)–\(maxScrollSpeed)")
        }
        return value
    }

    /// Resolves a local file value: a `file://` URL or a bare absolute
    /// path. Anything remote, relative, or disallowed by extension is
    /// refused. No shell evaluation, no network fetch, no existence
    /// probe (execution checks existence). Host-bearing `file://`
    /// URLs are remote file references and are refused.
    fileprivate static func localFile(
        _ raw: String, parameter: String, allowed: Set<String>
    ) throws -> URLLocalFile {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        if trimmed.contains("://") {
            guard let parsed = URL(string: trimmed), parsed.scheme?.lowercased() == "file" else {
                throw URLCommandError.remoteFileRefused(trimmed)
            }
            // `file://host/path` addresses a volume on another host;
            // Foundation may attempt to resolve it, so treat any host
            // (including `localhost`) as remote.
            if let host = parsed.host, !host.isEmpty {
                throw URLCommandError.remoteFileRefused(trimmed)
            }
            url = parsed
        } else {
            guard trimmed.hasPrefix("/") else {
                throw URLCommandError.invalidValue(parameter: parameter, expected: "absolute local path")
            }
            url = URL(fileURLWithPath: trimmed)
        }
        let standardized = url.standardizedFileURL
        guard standardized.path.hasPrefix("/") else {
            throw URLCommandError.invalidValue(parameter: parameter, expected: "absolute local path")
        }
        let ext = standardized.pathExtension.lowercased()
        guard allowed.contains(ext) else {
            throw URLCommandError.unsupportedFileType(ext.isEmpty ? "(none)" : ext)
        }
        return URLLocalFile(url: standardized)
    }
}
