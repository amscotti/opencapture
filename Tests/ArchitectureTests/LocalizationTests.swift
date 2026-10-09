import Foundation
import Testing

// MARK: - Localization backstop (release gate)

// Every user-facing string resolves through a String Catalog key owned
// by its module's *Strings accessor file. The per-module suites pin
// their key lists; these architecture tests backstop the whole tree:
// referenced keys must exist, catalogs must not carry dead keys, and
// view initializers must not embed user-facing sentences.

enum LocalizationChecks {
    /// Source directories scanned for key references, each with the
    /// catalog that must carry exactly those keys.
    static let catalogs: [(sourceDir: String, catalog: String)] = [
        ("App", "App/Localizable.xcstrings"),
        ("Sources/OCDesign", "Sources/OCDesign/Resources/Localizable.xcstrings"),
        ("Sources/OCUIOverlay", "Sources/OCUIOverlay/Resources/Localizable.xcstrings"),
        ("Sources/OCUISettings", "Sources/OCUISettings/Resources/Localizable.xcstrings"),
        ("Sources/OCUIEditor", "Sources/OCUIEditor/Resources/Localizable.xcstrings"),
        ("Sources/OCUIHistory", "Sources/OCUIHistory/Resources/Localizable.xcstrings"),
        ("Sources/OCUIRecording", "Sources/OCUIRecording/Resources/Localizable.xcstrings"),
        ("Sources/OCUIStudio", "Sources/OCUIStudio/Resources/Localizable.xcstrings"),
    ]

    /// Raw catalog keys referenced as `text("key")`,
    /// `catalogText("key")`, or `bundleFallback("key", …)`. The
    /// lowercase match excludes SwiftUI `Text("…")` view literals.
    /// Line comments are ignored so documentation cannot declare keys.
    static func keyReferences(in source: String) -> Set<String> {
        let code = strippingLineComments(source)
        guard
            let regex = try? NSRegularExpression(
                pattern: "(?<![A-Za-z_])(?:catalogText|bundleFallback|text)\\(\"([^\"\\\\]+)\"")
        else {
            return []
        }
        return allCaptureGroups(regex, in: code)
    }

    /// `localizedString(forKey: "key", …)` references, attributed to
    /// the bundle that resolves them: `OCDesignBundle` references
    /// belong to the OCDesign catalog however they are reached, and
    /// `Bundle.main` references belong to the App catalog.
    static func bundleKeyReferences(in source: String) -> (design: Set<String>, main: Set<String>) {
        let code = strippingLineComments(source)
        guard
            let regex = try? NSRegularExpression(
                pattern: "(OCDesignBundle\\.bundle|Bundle\\.main)\\.localizedString\\(forKey: \"([^\"\\\\]+)\"")
        else {
            return ([], [])
        }
        var design: Set<String> = []
        var main: Set<String> = []
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        for match in regex.matches(in: code, range: range) {
            guard match.numberOfRanges > 2,
                let receiverRange = Range(match.range(at: 1), in: code),
                let keyRange = Range(match.range(at: 2), in: code)
            else {
                continue
            }
            if code[receiverRange].hasPrefix("OCDesignBundle") {
                design.insert(String(code[keyRange]))
            } else {
                main.insert(String(code[keyRange]))
            }
        }
        return (design, main)
    }

    /// Stable `OC-…` raw values of `OCError.Code`. Each one resolves
    /// an `error.<code>.title` / `.message` pair built dynamically in
    /// `ErrorPresentation`, so the OCDesign catalog must carry them.
    static func errorCodeValues(in occoreSource: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "case [A-Za-z0-9_]+ = \"(OC-[A-Za-z]+-[0-9]+)\"") else {
            return []
        }
        return allCaptureGroups(regex, in: occoreSource)
    }

    /// Background library design IDs from `BackgroundDesign.allDesigns`.
    /// Each one resolves an `editor.background.design.<id>` and a
    /// `prefs.background.design.<id>` name built dynamically by the
    /// editor and settings title helpers.
    static func backgroundDesignIDs(in backgroundSource: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "id: \"([a-z][a-z0-9-]*)\"") else {
            return []
        }
        return allCaptureGroups(regex, in: backgroundSource)
    }

    static func strippingLineComments(_ source: String) -> String {
        source.components(separatedBy: "\n").map { line -> String in
            if let range = line.range(of: "//") {
                return String(line[..<range.lowerBound])
            }
            return line
        }.joined(separator: "\n")
    }

    static func allCaptureGroups(_ regex: NSRegularExpression, in code: String) -> Set<String> {
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return Set(
            regex.matches(in: code, range: range).compactMap { match in
                guard match.numberOfRanges > 1, let keyRange = Range(match.range(at: 1), in: code) else {
                    return nil
                }
                return String(code[keyRange])
            })
    }

    /// View/tooltip/accessibility/AppKit-title initializers whose
    /// literal argument is user-facing text.
    static let literalTriggers = [
        "Text(", "Button(", "Toggle(", "Picker(", "Section(", "LabeledContent(", "Menu(", "Label(",
        "TextField(", "SecureField(", "GroupBox(", "DisclosureGroup(", "help(", "accessibilityLabel(",
        "accessibilityHint(", "accessibilityValue(", "title: \"", "withTitle: \"", "messageText = \"",
        "informativeText = \"",
    ]

    /// Removes `\(…)` interpolations (nesting-aware) from a literal body.
    static func strippingInterpolations(_ literal: String) -> String {
        var out = ""
        var index = literal.startIndex
        while index < literal.endIndex {
            if literal[index] == "\\",
                literal.index(after: index) < literal.endIndex,
                literal[literal.index(after: index)] == "("
            {
                var depth = 0
                var cursor = literal.index(after: index)
                while cursor < literal.endIndex {
                    if literal[cursor] == "(" {
                        depth += 1
                    } else if literal[cursor] == ")" {
                        depth -= 1
                        if depth == 0 {
                            cursor = literal.index(after: cursor)
                            break
                        }
                    }
                    cursor = literal.index(after: cursor)
                }
                index = cursor
            } else {
                out.append(literal[index])
                index = literal.index(after: index)
            }
        }
        return out
    }

    /// `true` when the static remainder reads as a word: two or more
    /// consecutive ASCII letters. Numbers, ratios ("1:1"), symbols
    /// ("•", "←"), format punctuation, and single key-cap letters
    /// ("C") are not user-facing sentences.
    static func readsAsWords(_ staticText: String) -> Bool {
        staticText.range(of: "[A-Za-z]{2,}", options: .regularExpression) != nil
    }

    /// Offending literals as `line: literal` entries. Pure-comment
    /// lines are skipped; `catalogText("…")` is a key reference, not
    /// a view literal, and never triggers.
    static func hardcodedLiterals(in source: String) -> [String] {
        var findings: [String] = []
        let lines = source.components(separatedBy: "\n")
        for (offset, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") {
                continue
            }
            for trigger in literalTriggers {
                findings += triggerFindings(trigger, in: line, lineNumber: offset + 1)
            }
        }
        return findings
    }

    /// Findings for one trigger on one line. Non-literal matches
    /// (`Text(value)`) are skipped so a later literal on the same
    /// line still reports.
    static func triggerFindings(_ trigger: String, in line: String, lineNumber: Int) -> [String] {
        var searchFrom = line.startIndex
        while let triggerRange = line.range(of: trigger, range: searchFrom..<line.endIndex) {
            if isIdentifierChar(before: triggerRange.lowerBound, in: line) {
                searchFrom = triggerRange.upperBound
                continue
            }
            guard let literalStart = literalStart(for: trigger, at: triggerRange, in: line) else {
                searchFrom = triggerRange.upperBound
                continue
            }
            guard let literal = quotedLiteralBody(in: line, from: literalStart) else {
                return []
            }
            if readsAsWords(strippingInterpolations(literal)) {
                return ["\(lineNumber): \(trigger)\(literal)"]
            }
            return []
        }
        return []
    }

    /// Whether the trigger sits inside a longer identifier, as `Text(`
    /// does inside `catalogText(` (a key reference, not a literal).
    static func isIdentifierChar(before index: String.Index, in line: String) -> Bool {
        guard index > line.startIndex else {
            return false
        }
        let previous = line[line.index(before: index)]
        return previous.isLetter || previous == "_"
    }

    /// Index just past the literal's opening quote, or nil when the
    /// trigger takes no directly quoted first argument (`Text(value)`,
    /// `Button(action:)` pass through).
    static func literalStart(
        for trigger: String, at triggerRange: Range<String.Index>, in line: String
    ) -> String.Index? {
        if trigger.hasSuffix("\"") {
            return triggerRange.upperBound
        }
        guard let quote = line[triggerRange.upperBound...].firstIndex(of: "\"") else {
            return nil
        }
        let gap = line[triggerRange.upperBound..<quote]
        if !gap.trimmingCharacters(in: .whitespaces).isEmpty {
            return nil
        }
        return line.index(after: quote)
    }

    /// Body of the string literal opened before `from` (which points
    /// just past the opening quote), honouring backslash escapes.
    static func quotedLiteralBody(in line: String, from: String.Index) -> String? {
        var body = ""
        var index = from
        var escaped = false
        while index < line.endIndex {
            let character = line[index]
            if escaped {
                body.append(character)
                escaped = false
            } else if character == "\\" {
                body.append(character)
                escaped = true
            } else if character == "\"" {
                return body
            } else {
                body.append(character)
            }
            index = line.index(after: index)
        }
        return nil
    }
}

@Suite struct LocalizationTests {
    @Test func catalogKeysMatchDeclaredKeys() throws {
        let families = try LocalizationFamilies.load()
        #expect(!families.errorCodes.isEmpty, "OCError.Code parse found no codes")
        #expect(!families.designIDs.isEmpty, "BackgroundDesign parse found no IDs")
        for (sourceDir, catalogPath) in LocalizationChecks.catalogs {
            let declared = try families.declaredKeys(under: sourceDir)
            let shipped = try LocalizationFamilies.shippedKeys(catalogPath: catalogPath)
            let detail =
                "\(catalogPath): declared \(declared.subtracting(shipped).sorted()) missing, "
                + "dead \(shipped.subtracting(declared).sorted()) unreferenced"
            #expect(declared == shipped, Comment(rawValue: detail))
        }
    }

    @Test func noHardcodedUserFacingLiterals() throws {
        let manifest = try RepoLayout.loadManifest()
        var findings: [String] = []
        for (name, entry) in manifest.targets.sorted(by: { $0.key < $1.key }) {
            guard name == "App" || entry.layer == 2 else {
                continue
            }
            for file in RepoLayout.swiftFiles(under: entry.sourceDir) {
                let source = try String(contentsOf: file, encoding: .utf8)
                for finding in LocalizationChecks.hardcodedLiterals(in: source) {
                    findings.append("\(entry.sourceDir)/\(file.lastPathComponent):\(finding)")
                }
            }
        }
        let detail = "hardcoded user-facing literals:\n\(findings.joined(separator: "\n"))"
        #expect(findings.isEmpty, Comment(rawValue: detail))
    }
}

@Suite struct LocalizationCheckerTests {
    @Test func keyReferencesFindRawKeys() {
        let source = """
            public static var ok: String { text("common.ok") }
            Button(catalogText("common.retry")) { dismiss() }
            Text("1:1").tag(1)
            // text("commented.out") must not declare a key
            return bundleFallback("error.generic.title", default: "Broken")
            """
        #expect(
            LocalizationChecks.keyReferences(in: source) == ["common.ok", "common.retry", "error.generic.title"])
    }

    @Test func bundleReferencesAttributeReceivers() {
        let source = """
            OCDesignBundle.bundle.localizedString(forKey: "common.ok", value: "OK", table: nil)
            Bundle.main.localizedString(forKey: "app.quit", value: nil, table: nil)
            """
        let refs = LocalizationChecks.bundleKeyReferences(in: source)
        #expect(refs.design == ["common.ok"])
        #expect(refs.main == ["app.quit"])
    }

    @Test func dynamicFamiliesParseFromOwners() {
        let errors = """
            public enum Code: String, Sendable {
                case fileStageFailed = "OC-FILE-001"
                case soundFailed = "OC-PLAT-003"
            }
            """
        #expect(LocalizationChecks.errorCodeValues(in: errors) == ["OC-FILE-001", "OC-PLAT-003"])
        let designs = """
            BackgroundDesign(
                id: "solid-graphite", name: "Graphite", category: .solid, spec: other)
            """
        #expect(LocalizationChecks.backgroundDesignIDs(in: designs) == ["solid-graphite"])
    }

    @Test func interpolationStrippingIsNestingAware() {
        #expect(LocalizationChecks.strippingInterpolations(#"\(a) (\(b))"#) == " ()")
        #expect(LocalizationChecks.strippingInterpolations(#"\(format(x, "\(y)"))!"#) == "!")
    }

    @Test func wordHeuristicSeparatesSentencesFromSymbols() {
        #expect(LocalizationChecks.readsAsWords("Save image"))
        #expect(LocalizationChecks.readsAsWords("(Space)"))
        #expect(!LocalizationChecks.readsAsWords("1:1"))
        #expect(!LocalizationChecks.readsAsWords("•"))
        #expect(!LocalizationChecks.readsAsWords("(⌘S)"))
        #expect(!LocalizationChecks.readsAsWords("() ()"))
        #expect(!LocalizationChecks.readsAsWords(""))
    }

    @Test func hardcodedLiteralsFlagsSentencesOnly() {
        let source = """
            Text("Export finished")
            Text("1:1").tag(1)
            Button(action: { save() }) { Image(systemName: "square.and.arrow.up") }
            Text("\\(name), \\(info)")
            alert.messageText = presented.title
            alert.addButton(withTitle: "Delete everything")
            """
        let findings = LocalizationChecks.hardcodedLiterals(in: source)
        #expect(findings.count == 2)
        #expect(findings[0].contains("Export finished"))
        #expect(findings[1].contains("Delete everything"))
    }
}
