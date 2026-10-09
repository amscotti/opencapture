import Foundation
import Testing

// MARK: - Shortcut reference sync (release gate)

// docs/shortcuts.md's registry region is generated from the live
// command registry by Tools/generate-shortcuts.py. This test re-derives
// the registry facts in Swift and pins the doc to them: action sets,
// English titles, default bindings, and availability. Notes prose is
// hand-written and not pinned.

enum ShortcutSyncChecks {
    struct RegistryEntry: Equatable {
        let rawID: String
        let title: String
        let eligible: Bool
        let bindingNil: Bool
        let available: Bool
    }

    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at: index), in: text) else {
                    return ""
                }
                return String(text[range])
            }
        }
    }

    static func actionIDs(in source: String) -> [String: String] {
        var map: [String: String] = [:]
        for groups in matches("public static let (\\w+) = ActionID\\(\"([^\"]+)\"\\)", in: source) {
            map[groups[1]] = groups[2]
        }
        return map
    }

    static func accessorKeys(in source: String) -> [String: String] {
        var map: [String: String] = [:]
        for groups in matches("static var (\\w+).*?(?:text\\(|forKey: )\"([^\"]+)\"", in: source) {
            map[groups[1]] = groups[2]
        }
        return map
    }

    static func registryEntries(
        commandCenter: String, actionIDs: [String: String], titles: [String: String]
    ) -> [RegistryEntry] {
        commandCenter.components(separatedBy: "CommandMetadata(").dropFirst().compactMap { block in
            let end = block.range(of: "\n        ]")?.lowerBound ?? block.endIndex
            let chunk = String(block[..<end])
            func first(_ pattern: String) -> String? {
                matches(pattern, in: chunk).first.map { $0[1] }
            }
            guard
                let name = first("action: \\.(\\w+)"),
                let accessor = first("title: OCAppStrings\\.(\\w+)"),
                let eligible = first("globallyEligible: (true|false)"),
                let available = first("available: (true|false)")
            else {
                return nil
            }
            let bindingNil = chunk.range(of: "defaultBinding: nil") != nil
            return RegistryEntry(
                rawID: actionIDs[name] ?? "??\(name)??",
                title: titles[accessor] ?? "??\(accessor)??",
                eligible: eligible == "true",
                bindingNil: bindingNil,
                available: available == "true")
        }
    }

    /// One doc table row shaped `| Title (`id`) | … |`.
    struct DocRow {
        let title: String
        let rawID: String
        let second: String
    }

    static func docRows(in section: String) -> [DocRow] {
        section.components(separatedBy: "\n").compactMap { parseRow($0) }
    }

    static func parseRow(_ line: String) -> DocRow? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("|"), !trimmed.hasPrefix("|---"), trimmed.contains("`") else {
            return nil
        }
        let cells = trimmed.stripPrefixSuffixBar().split(separator: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard cells.count >= 2, cells[0] != "Action" else {
            return nil
        }
        guard
            let openTick = cells[0].firstIndex(of: "`"),
            let closeTick = cells[0].lastIndex(of: "`"),
            openTick != closeTick
        else {
            return nil
        }
        let title = cells[0][..<openTick].trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "() "))
        let rawID = String(cells[0][cells[0].index(after: openTick)..<closeTick])
        return DocRow(title: String(title), rawID: rawID, second: cells[1])
    }
}

extension String {
    fileprivate func stripPrefixSuffixBar() -> String {
        var copy = self
        if copy.hasPrefix("|") {
            copy.removeFirst()
        }
        if copy.hasSuffix("|") {
            copy.removeLast()
        }
        return copy
    }
}

@Suite struct ShortcutSyncTests {
    @Test func shortcutReferenceMatchesRegistry() throws {
        let root = RepoLayout.root
        func read(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path, isDirectory: false), encoding: .utf8)
        }
        let ids = ShortcutSyncChecks.actionIDs(in: try read("Sources/OCCore/ActionID.swift"))
        #expect(!ids.isEmpty)
        let accessorKeys = ShortcutSyncChecks.accessorKeys(in: try read("App/OCAppStrings.swift"))
        let catalogData = try Data(
            contentsOf: root.appendingPathComponent(
                "App/Localizable.xcstrings", isDirectory: false))
        let catalog = try #require(try JSONSerialization.jsonObject(with: catalogData) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        var titles: [String: String] = [:]
        for (accessor, key) in accessorKeys {
            let entry = strings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            let english = localizations?["en"] as? [String: Any]
            let unit = english?["stringUnit"] as? [String: Any]
            titles[accessor] = unit?["value"] as? String
        }
        let entries = ShortcutSyncChecks.registryEntries(
            commandCenter: try read("App/CommandCenter.swift"), actionIDs: ids, titles: titles)
        #expect(!entries.isEmpty)

        let doc = try read("docs/shortcuts.md")
        let generated = try #require(doc.components(separatedBy: "<!-- shortcuts:begin -->").last)
        let region = try #require(generated.components(separatedBy: "<!-- shortcuts:end -->").first)
        #expect(region.contains("Generated from the live command registry"))
        let halves = region.components(separatedBy: "## Non-global commands")
        #expect(halves.count == 2)
        let globalRows = ShortcutSyncChecks.docRows(in: halves[0])
        let nonglobalRows = ShortcutSyncChecks.docRows(in: halves[1])

        let globalEntries = entries.filter { $0.eligible }
        #expect(Set(globalRows.map { $0.rawID }) == Set(globalEntries.map { $0.rawID }))
        for row in globalRows {
            let entry = try #require(globalEntries.first { $0.rawID == row.rawID })
            #expect(row.title == entry.title, "title drift for \(row.rawID)")
            if entry.bindingNil {
                #expect(row.second == "unbound", "binding drift for \(row.rawID)")
            } else {
                #expect(!row.second.isEmpty && row.second != "unbound", "binding drift for \(row.rawID)")
            }
        }
        let nonglobalEntries = entries.filter { !$0.eligible }
        #expect(Set(nonglobalRows.map { $0.rawID }) == Set(nonglobalEntries.map { $0.rawID }))
        for row in nonglobalRows {
            let entry = try #require(nonglobalEntries.first { $0.rawID == row.rawID })
            #expect(row.title == entry.title, "title drift for \(row.rawID)")
            #expect(row.second == "Available", "\(row.rawID) availability drift")
        }
    }
}
