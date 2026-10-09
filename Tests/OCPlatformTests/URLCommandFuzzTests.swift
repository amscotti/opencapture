import Foundation
import OCCore
import OCPlatform
import Testing

@Suite struct URLCommandFuzzTests {
    /// Documented command shapes from the help surface. Mutants derive
    /// from these, so the fuzz exercises real parameter paths.
    static let corpus = [
        "opencapture://capture?mode=area&copy=true&save=false",
        "opencapture://capture?x=10&y=20&width=300&height=200",
        "opencapture://capture?mode=display&display=1",
        "opencapture://annotate?file=/tmp/shot.png",
        "opencapture://pin?file=/tmp/shot.png",
        "opencapture://ocr?source=clipboard",
        "opencapture://scroll?direction=vertical&mode=auto&speed=1.5",
        "opencapture://history",
        "opencapture://history?action=restore&id=123E4567-E89B-12D3-A456-426614174000",
        "opencapture://settings?pane=shortcuts",
        "opencapture://record?mode=area&gif=false",
    ]

    static let panes: Set<String> = [
        "general", "screenshots", "recording", "annotate", "background",
        "quickAccess", "shortcuts", "history", "advanced", "about",
    ]

    @Test func corpusCommandsAllParse() {
        // Sanity: unmutated corpus entries succeed, so fuzz failures
        // below come from the mutations, not a stale corpus.
        for raw in Self.corpus {
            guard let url = URL(string: raw) else {
                Issue.record("corpus URL does not construct: \(raw)")
                continue
            }
            let result = URLCommandParser.parse(url, settingsPanes: Self.panes)
            guard case .success = result else {
                Issue.record("corpus URL stopped parsing: \(raw) -> \(result)")
                continue
            }
        }
    }

    @Test func mutatedCommandsNeverTrapAndStayTyped() {
        // Deterministic string-mutation fuzz: every mutant parses to a
        // URLCommand or a documented URLCommandError. The Result type
        // already rules out throws; the exhaustive switch below rules
        // out unmapped failures, and completion rules out traps/hangs.
        var rng = URLFuzzRNG(seed: 0x07E1_F02D)
        var seenSuccess = false
        for _ in 0..<1024 {
            let seed = Self.corpus[Int(rng.next() % UInt64(Self.corpus.count))]
            let mutant = mutate(seed, rng: &rng)
            guard let url = URL(string: mutant) else {
                continue
            }
            let result = URLCommandParser.parse(url, settingsPanes: Self.panes)
            switch result {
            case .success:
                seenSuccess = true
            case .failure(let error):
                _ = describe(error)
            }
        }
        #expect(seenSuccess, "fuzz never produced a successful parse")
    }

    @Test func hostBearingFileURLsAreRefused() throws {
        // `file://host/path` addresses a volume on another host; the
        // parser must treat any host as remote (no-network policy).
        for raw in [
            "opencapture://annotate?file=file://server/share/a.png",
            "opencapture://pin?file=file://localhost/tmp/a.png",
        ] {
            let url = try #require(URL(string: raw))
            let result = URLCommandParser.parse(url, settingsPanes: Self.panes)
            guard case .failure(.remoteFileRefused) = result else {
                Issue.record("host-bearing file URL not refused: \(raw) -> \(result)")
                continue
            }
        }
    }

    @Test func hostileShapesRejectCleanly() {
        let hostile = [
            "opencapture://capture?" + String(repeating: "x=1&", count: 500) + "mode=area",
            "opencapture://capture?" + String(repeating: "a", count: 10_000),
            "opencapture://settings?pane=\(String(repeating: "b", count: 4096))",
            "opencapture://capture?mode=area%00&copy=%ff%fe",
            "opencapture://capture?mode=\u{202E}era&save=\u{FEFF}true",
            "OPENCAPTURE://CAPTURE?MODE=AREA",
            "opencapture://capture?mode=area&mode=window",
            "opencapture://capture?=empty&==&mode",
            "opencapture://",
            "opencapture://?mode=area",
            "file:///etc/passwd",
            "opencapture://capture?file=https://example.com/shot.png",
            "opencapture://capture?file=file:///etc/passwd",
        ]
        for raw in hostile {
            guard let url = URL(string: raw) else {
                continue
            }
            let result = URLCommandParser.parse(url, settingsPanes: Self.panes)
            if case .success(let command) = result {
                // Only the case-folded capture may succeed; everything
                // else must reject (remote files in particular).
                #expect(
                    raw.hasPrefix("OPENCAPTURE"),
                    "hostile input parsed successfully: \(raw) -> \(command)")
            }
        }
    }

    /// Exhaustive over URLCommandError: adding a case without handling
    /// it here fails the build, which is the point.
    private func describe(_ error: URLCommandError) -> String {
        switch error {
        case .unsupportedScheme(let scheme):
            return "scheme:\(scheme)"
        case .missingCommand:
            return "missing-command"
        case .unknownCommand(let command):
            return "unknown:\(command)"
        case .duplicateParameter(let parameter):
            return "duplicate:\(parameter)"
        case .unknownParameter(let command, let parameter):
            return "unknown-param:\(command):\(parameter)"
        case .invalidValue(let parameter, let expected):
            return "invalid:\(parameter):\(expected)"
        case .remoteFileRefused(let value):
            return "remote:\(value)"
        case .unsupportedFileType(let value):
            return "type:\(value)"
        }
    }

    private func mutate(_ seed: String, rng: inout URLFuzzRNG) -> String {
        var chars = Array(seed)
        switch rng.next() % 5 {
        case 0:
            // Flip bytes to printable soup.
            let soup = Array("?&=:/.%0123456789azAZ-_~ ")
            let hits = 1 + Int(rng.next() % 4)
            for _ in 0..<hits {
                chars[Int(rng.next() % UInt64(chars.count))] = soup[Int(rng.next() % UInt64(soup.count))]
            }
        case 1:
            // Truncate.
            let length = Int(rng.next() % UInt64(chars.count + 1))
            chars = Array(chars.prefix(length))
        case 2:
            // Duplicate a random span (parameter repeats, scheme stutter).
            let start = Int(rng.next() % UInt64(chars.count))
            let length = 1 + Int(rng.next() % 8)
            let span = chars[start..<min(chars.count, start + length)]
            chars.insert(contentsOf: span, at: min(chars.count, start + length))
        case 3:
            // Inject hostile tokens.
            let tokens = ["..", "%00", "%2e%2e", "file://", "https://", "\u{0}", "\u{202E}", " ", "\n", "?"]
            chars.insert(
                contentsOf: tokens[Int(rng.next() % UInt64(tokens.count))],
                at: Int(rng.next() % UInt64(chars.count + 1)))
        default:
            // Case-flip a random run.
            let start = Int(rng.next() % UInt64(chars.count))
            let length = 1 + Int(rng.next() % 6)
            for index in start..<min(chars.count, start + length) {
                let scalar = chars[index]
                let flipped = String(scalar).uppercased()
                chars[index] = flipped.first ?? scalar
            }
        }
        return String(chars)
    }
}

/// SplitMix64: deterministic PRNG for the URL fuzz. Fixed seed,
/// no entropy, stable across runs and machines.
private struct URLFuzzRNG {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixer = state
        mixer = (mixer ^ (mixer >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixer = (mixer ^ (mixer >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixer ^ (mixer >> 31)
    }
}
