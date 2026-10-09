import Foundation
import OCCore

/// Local `opencapture://` command vocabulary (WF-09): validated
/// commands, local file references, and parser failures. The parser
/// lives in URLCommandParser.swift; busy/disabled verdicts belong to
/// the dispatcher, which shares availability checks with menus.
public enum URLCommandScheme {
    public static let scheme = "opencapture"
}

/// A validated local command. Recording commands parse but the
/// dispatcher reports them unavailable until the recording engine ships.
public enum URLCommand: Sendable, Equatable {
    public enum CaptureMode: String, Sendable {
        case area
        case window
        case display
    }

    public struct Region: Sendable, Equatable {
        public let minX: Int
        public let minY: Int
        public let width: Int
        public let height: Int

        public init(minX: Int, minY: Int, width: Int, height: Int) {
            self.minX = minX
            self.minY = minY
            self.width = width
            self.height = height
        }
    }

    public enum OCRSource: Sendable, Equatable {
        case selection
        case clipboard
        case file(URLLocalFile)
    }

    public enum ScrollMode: String, Sendable {
        case auto
        case manual
    }

    public enum ScrollDirection: String, Sendable {
        case vertical
        case horizontal
    }

    public enum HistoryAction: Sendable, Equatable {
        case open
        case restore(id: UUID)
    }

    case capture(mode: CaptureMode?, copy: Bool?, save: Bool?, region: Region?, display: Int?)
    case allInOne
    case annotate(file: URLLocalFile?, clipboard: Bool)
    case pin(file: URLLocalFile)
    case ocr(source: OCRSource)
    case scroll(mode: ScrollMode?, direction: ScrollDirection?, speed: Double?)
    case history(action: HistoryAction)
    case desktop(enabled: Bool)
    case settings(pane: String?)
    case record(mode: CaptureMode?, gif: Bool)
}

/// A validated local file reference: an absolute path that arrived as a
/// `file://` URL or a bare absolute path, with an allowed extension.
/// Remote URLs and relative paths never produce this value.
public struct URLLocalFile: Sendable, Equatable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }
}

/// Parser failures. Every case maps to `urlCommandInvalid` with details
/// naming the offending parameter; nothing here executes.
public enum URLCommandError: Error, Sendable, Equatable {
    case unsupportedScheme(String)
    case missingCommand
    case unknownCommand(String)
    case duplicateParameter(String)
    case unknownParameter(command: String, parameter: String)
    case invalidValue(parameter: String, expected: String)
    case remoteFileRefused(String)
    case unsupportedFileType(String)

    public var ocError: OCError {
        switch self {
        case .unsupportedScheme(let scheme):
            return OCError(code: .urlCommandInvalid, details: ["reason": "scheme", "value": scheme])
        case .missingCommand:
            return OCError(code: .urlCommandInvalid, details: ["reason": "missing-command"])
        case .unknownCommand(let command):
            return OCError(code: .urlCommandInvalid, details: ["reason": "unknown-command", "value": command])
        case .duplicateParameter(let name):
            return OCError(code: .urlCommandInvalid, details: ["reason": "duplicate", "parameter": name])
        case .unknownParameter(let command, let parameter):
            return OCError(
                code: .urlCommandInvalid,
                details: ["reason": "unknown-parameter", "command": command, "parameter": parameter])
        case .invalidValue(let parameter, let expected):
            return OCError(
                code: .urlCommandInvalid,
                details: ["reason": "invalid-value", "parameter": parameter, "expected": expected])
        case .remoteFileRefused(let value):
            return OCError(code: .urlCommandInvalid, details: ["reason": "remote-file", "value": value])
        case .unsupportedFileType(let value):
            return OCError(code: .urlCommandInvalid, details: ["reason": "file-type", "value": value])
        }
    }
}
