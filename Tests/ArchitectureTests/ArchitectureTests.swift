import Foundation
import Testing

// MARK: - Manifest model (mirrors docs/architecture/imports.json)

struct ImportsManifest: Decodable {
    let schemaVersion: Int
    let targets: [String: TargetEntry]
}

struct TargetEntry: Decodable {
    let layer: Int
    let sourceDir: String
    let project: [String]
    let frameworks: [String]
}

// MARK: - Checkers (pure; fixtures prove each one fails for its reason)

enum ArchitectureChecks {
    /// Direct `import` module names in one source file.
    static func directImports(of source: String) -> Set<String> {
        var modules: Set<String> = []
        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let withoutAttribute: String
            if trimmed.hasPrefix("@testable") {
                withoutAttribute = String(trimmed.dropFirst("@testable".count)).trimmingCharacters(in: .whitespaces)
            } else {
                withoutAttribute = trimmed
            }
            guard withoutAttribute.hasPrefix("import ") else {
                continue
            }
            let remainder = withoutAttribute.dropFirst("import ".count).trimmingCharacters(in: .whitespaces)
            // Handles `import Module`, `import struct Module.Symbol`, `import Module.Sub`.
            let head = remainder.split(separator: " ", maxSplits: 1).last ?? Substring(remainder)
            let module = head.split(separator: ".").first.map(String.init) ?? ""
            if module.first?.isUppercase == true {
                modules.insert(module)
            }
        }
        return modules
    }

    static func hasTestableImport(_ source: String) -> Bool {
        source.components(separatedBy: "\n").contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("@testable import")
        }
    }

    /// Forbidden network entry points (kept in sync with ADR-0005).
    static let forbiddenNetworkTokens = [
        "URLSession",
        "NSURLConnection",
        "URLRequest",
        "import Network",
        "NWConnection",
        "NWListener",
        "NWParameters",
        "NWEndpoint",
        "NWBrowser",
        "NWPathMonitor",
        "CFSocket",
        "CFStreamCreatePairWithSocket",
        "getaddrinfo",
        "WKWebView",
        "NEFilterProvider",
    ]

    static func networkViolations(in source: String) -> [String] {
        forbiddenNetworkTokens.filter { source.contains($0) }
    }

    /// Milestone references (a capital P plus a single digit). Excludes
    /// color names like `Display-P3` (letter/dash before the token
    /// disqualifies it).
    static func phaseReferences(in source: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_-])P[0-8](?![A-Za-z0-9_])") else {
            return ["regex-unavailable"]
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return regex.matches(in: source, range: range).map { match in
            String(source[Range(match.range, in: source) ?? source.startIndex..<source.startIndex])
        }
    }

    /// Returns one cycle path when the project graph is cyclic, else nil.
    static func findCycle(in graph: [String: [String]]) -> [String]? {
        var permanent: Set<String> = []
        var stack: [String] = []
        func visit(_ node: String) -> [String]? {
            if let index = stack.firstIndex(of: node) {
                return Array(stack[index...]) + [node]
            }
            if permanent.contains(node) {
                return nil
            }
            stack.append(node)
            for next in graph[node] ?? [] {
                if let cycle = visit(next) {
                    return cycle
                }
            }
            stack.removeLast()
            permanent.insert(node)
            return nil
        }
        for node in graph.keys.sorted() {
            if let cycle = visit(node) {
                return cycle
            }
        }
        return nil
    }

    /// `(package, product)` pairs from `dependencies:` blocks in project.yml.
    static func packageDependencies(in projectYAML: String) -> [(package: String, product: String?)] {
        var pairs: [(String, String?)] = []
        var pendingPackage: String?
        for line in projectYAML.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- package:") {
                if let pending = pendingPackage {
                    pairs.append((pending, nil))
                }
                pendingPackage = trimmed.dropFirst("- package:".count).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("product:"), let pending = pendingPackage {
                pairs.append((pending, trimmed.dropFirst("product:".count).trimmingCharacters(in: .whitespaces)))
                pendingPackage = nil
            } else if trimmed.hasPrefix("- "), pendingPackage != nil {
                pairs.append((pendingPackage ?? "", nil))
                pendingPackage = nil
            }
        }
        if let pending = pendingPackage {
            pairs.append((pending, nil))
        }
        return pairs
    }
}

// MARK: - Repository access

enum RepoLayout {
    static var root: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        return thisFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func swiftFiles(under relativeDir: String) -> [URL] {
        let base = root.appendingPathComponent(relativeDir, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    static func loadManifest() throws -> ImportsManifest {
        let url = root.appendingPathComponent("docs/architecture/imports.json", isDirectory: false)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ImportsManifest.self, from: data)
    }
}

// MARK: - Tests against the real tree

/// The only sanctioned layer-1-to-layer-1 project edges. Any new
/// same-layer engine edge fails `projectGraphIsAcyclicAndLayered`
/// until it is deliberately listed here.
private let allowedLayer1Peers: [String: Set<String>] = [
    "OCExport": ["OCSettings"],
    // The annotation document embeds background state and consumes
    // cached text bounds for the highlighter (module map §5.3).
    "OCAnnotation": ["OCBackground", "OCText"],
    // Recording orchestration encodes through the shared export path
    // (module map §5.3: OCRecording consumes OCExport).
    "OCRecording": ["OCExport"],
    // Studio edits the recording bundle in place: journal/source
    // types and the overlay compositor (OCRecording), frame
    // backgrounds (OCBackground), and the shared encode path
    // (OCExport). Duplicating the bundle contract would fork it.
    "OCStudio": ["OCRecording", "OCBackground", "OCExport"],
]

@Suite struct ArchitectureTests {
    @Test func manifestCoversEveryShippingTarget() throws {
        let manifest = try RepoLayout.loadManifest()
        #expect(manifest.schemaVersion == 1)
        // Every manifest target exists and holds Swift sources.
        for (name, entry) in manifest.targets {
            let files = RepoLayout.swiftFiles(under: entry.sourceDir)
            #expect(!files.isEmpty, "manifest target \(name) has no Swift sources under \(entry.sourceDir)")
        }
        // Every source directory is in the manifest (no unlisted targets).
        let sourcesRoot = RepoLayout.root.appendingPathComponent("Sources", isDirectory: true)
        let dirs = try FileManager.default.contentsOfDirectory(atPath: sourcesRoot.path)
        let manifestDirs = Set(manifest.targets.values.map { $0.sourceDir })
        for dir in dirs {
            #expect(manifestDirs.contains("Sources/\(dir)"), "Sources/\(dir) is missing from imports.json")
        }
        #expect(manifestDirs.contains("App"), "App target is missing from imports.json")
    }

    @Test func declaredImportsMatchSourceExactly() throws {
        let manifest = try RepoLayout.loadManifest()
        for (name, entry) in manifest.targets.sorted(by: { $0.key < $1.key }) {
            var actual: Set<String> = []
            for file in RepoLayout.swiftFiles(under: entry.sourceDir) {
                let source = try String(contentsOf: file, encoding: .utf8)
                actual.formUnion(ArchitectureChecks.directImports(of: source))
                #expect(
                    !ArchitectureChecks.hasTestableImport(source),
                    "@testable import in shipping source \(file.lastPathComponent)"
                )
            }
            let declared = Set(entry.project + entry.frameworks)
            #expect(actual == declared, "\(name): actual imports \(actual.sorted()) != declared \(declared.sorted())")
        }
    }

    @Test func projectGraphIsAcyclicAndLayered() throws {
        let manifest = try RepoLayout.loadManifest()
        let graph = Dictionary(uniqueKeysWithValues: manifest.targets.map { ($0.key, $0.value.project) })
        #expect(ArchitectureChecks.findCycle(in: graph) == nil)
        for (name, entry) in manifest.targets {
            for dependency in entry.project {
                let target = try #require(
                    manifest.targets[dependency],
                    "\(name) depends on unlisted target \(dependency)"
                )
                // The module map (§5.3) lists OCDesign — the shared token /
                // component library — as a dependency of every UI module.
                // Engines likewise use OCCore "and explicitly allowed
                // peers": only the edges below may run layer-1 to
                // layer-1 (each also covered by the acyclic check above).
                // Everything else points strictly downward.
                if entry.layer == 2 && dependency == "OCDesign" {
                    continue
                }
                if entry.layer == 1 && target.layer == 1 {
                    #expect(
                        allowedLayer1Peers[name]?.contains(dependency) == true,
                        "\(name) → \(dependency) is not an explicitly allowed layer-1 peer edge")
                    continue
                }
                #expect(target.layer < entry.layer, "\(name) (layer \(entry.layer)) must only depend on lower layers")
            }
        }
    }

    @Test func coreModuleStaysMinimal() throws {
        let manifest = try RepoLayout.loadManifest()
        let core = try #require(manifest.targets["OCCore"])
        #expect(core.project.isEmpty)
        #expect(Set(core.frameworks).isSubset(of: ["Foundation", "CoreGraphics", "OSLog"]))
    }

    @Test func enginesNeverImportUI() throws {
        let manifest = try RepoLayout.loadManifest()
        for (name, entry) in manifest.targets where entry.layer <= 1 {
            #expect(!entry.frameworks.contains("SwiftUI"), "\(name) must not import SwiftUI")
            for dependency in entry.project {
                let target = try #require(manifest.targets[dependency])
                #expect(target.layer <= 1, "\(name) must not depend on UI module \(dependency)")
            }
        }
    }

    @Test func shippingSourceHasNoNetworkEntryPoints() throws {
        let manifest = try RepoLayout.loadManifest()
        for (name, entry) in manifest.targets {
            for file in RepoLayout.swiftFiles(under: entry.sourceDir) {
                let source = try String(contentsOf: file, encoding: .utf8)
                let violations = ArchitectureChecks.networkViolations(in: source)
                #expect(violations.isEmpty, "\(name)/\(file.lastPathComponent): \(violations)")
            }
        }
    }

    @Test func shippingSourceHasNoMilestoneReferences() throws {
        let manifest = try RepoLayout.loadManifest()
        for (name, entry) in manifest.targets {
            for file in RepoLayout.swiftFiles(under: entry.sourceDir) {
                let source = try String(contentsOf: file, encoding: .utf8)
                let references = ArchitectureChecks.phaseReferences(in: source)
                #expect(references.isEmpty, "\(name)/\(file.lastPathComponent): \(references)")
            }
        }
    }

    @Test func spikeFenceHolds() throws {
        let packageManifest = try String(
            contentsOf: RepoLayout.root.appendingPathComponent("Package.swift", isDirectory: false),
            encoding: .utf8
        )
        #expect(!packageManifest.contains("Spikes"))
        let projectYAML = try String(
            contentsOf: RepoLayout.root.appendingPathComponent("project.yml", isDirectory: false),
            encoding: .utf8
        )
        #expect(!projectYAML.contains("Spikes"))
        #expect(RepoLayout.swiftFiles(under: "Spikes").isEmpty)
    }

    @Test func appPackageProductsMatchManifest() throws {
        let manifest = try RepoLayout.loadManifest()
        let app = try #require(manifest.targets["App"])
        let projectYAML = try String(
            contentsOf: RepoLayout.root.appendingPathComponent("project.yml", isDirectory: false),
            encoding: .utf8
        )
        // The manifest records exact source imports; project.yml declares link
        // dependencies, which must cover every used import and name only
        // known targets (linking an extra product is allowed).
        let products = Set(
            ArchitectureChecks.packageDependencies(in: projectYAML).compactMap { pair -> String? in
                guard pair.package == "OpenCaptureLibs" else {
                    return nil
                }
                return pair.product
            }
        )
        #expect(Set(app.project).isSubset(of: products))
        #expect(products.isSubset(of: Set(manifest.targets.keys)))
    }
}

// MARK: - Negative fixtures: each checker must fail for its intended reason

@Suite struct ArchitectureFixtureTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func importParserFindsDirectImports() throws {
        let source = try fixture("import-sample")
        #expect(ArchitectureChecks.directImports(of: source) == ["Foundation", "SwiftUI"])
        #expect(ArchitectureChecks.hasTestableImport(source))
    }

    @Test func networkCheckerFlagsForbiddenTokens() throws {
        let source = try fixture("network-sample")
        let violations = ArchitectureChecks.networkViolations(in: source)
        #expect(violations.contains("import Network"))
        #expect(violations.contains("URLSession"))
        #expect(violations.contains("NWConnection"))
    }

    @Test func milestoneCheckerFlagsReferences() throws {
        let source = try fixture("milestone-sample")
        #expect(!ArchitectureChecks.phaseReferences(in: source).isEmpty)
    }

    @Test func colorNamesAreNotMilestoneReferences() throws {
        let source = try fixture("clean-sample")
        #expect(ArchitectureChecks.phaseReferences(in: source).isEmpty)
        #expect(ArchitectureChecks.networkViolations(in: source).isEmpty)
    }

    @Test func cycleDetectorFindsCycles() {
        #expect(ArchitectureChecks.findCycle(in: ["A": ["B"], "B": ["A"]]) != nil)
        #expect(ArchitectureChecks.findCycle(in: ["A": ["B"], "B": []]) == nil)
        #expect(ArchitectureChecks.findCycle(in: ["A": ["A"]]) != nil)
    }
}
