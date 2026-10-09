import Foundation
import Testing

/// Dynamically built key families plus cross-module key uses.
/// Error codes resolve `error.<code>.title/message` in OCDesign;
/// design IDs resolve per-surface background names; the app resolves
/// shared `common.*` buttons from the OCDesign catalog.
struct LocalizationFamilies {
    let errorCodes: Set<String>
    let designIDs: Set<String>
    let designBundleRefs: Set<String>

    static func load() throws -> LocalizationFamilies {
        let errorSource = try read("Sources/OCCore/OCError.swift")
        let designSource = try read("Sources/OCBackground/BackgroundDesign.swift")
        var refs: Set<String> = []
        for (sourceDir, _) in LocalizationChecks.catalogs {
            for file in RepoLayout.swiftFiles(under: sourceDir) {
                let source = try String(contentsOf: file, encoding: .utf8)
                refs.formUnion(LocalizationChecks.bundleKeyReferences(in: source).design)
            }
        }
        return LocalizationFamilies(
            errorCodes: LocalizationChecks.errorCodeValues(in: errorSource),
            designIDs: LocalizationChecks.backgroundDesignIDs(in: designSource),
            designBundleRefs: refs)
    }

    func declaredKeys(under sourceDir: String) throws -> Set<String> {
        var declared: Set<String> = []
        for file in RepoLayout.swiftFiles(under: sourceDir) {
            let source = try String(contentsOf: file, encoding: .utf8)
            declared.formUnion(LocalizationChecks.keyReferences(in: source))
        }
        if sourceDir == "Sources/OCDesign" {
            declared.formUnion(designBundleRefs)
            for code in errorCodes {
                declared.insert("error.\(code).title")
                declared.insert("error.\(code).message")
            }
        }
        if sourceDir == "Sources/OCUIEditor" {
            for id in designIDs {
                declared.insert("editor.background.design.\(id)")
            }
        }
        if sourceDir == "Sources/OCUISettings" {
            for id in designIDs {
                declared.insert("prefs.background.design.\(id)")
            }
        }
        return declared
    }

    static func shippedKeys(catalogPath: String) throws -> Set<String> {
        let url = RepoLayout.root.appendingPathComponent(catalogPath, isDirectory: false)
        let data = try Data(contentsOf: url)
        guard
            let catalog = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let strings = catalog["strings"] as? [String: Any]
        else {
            throw LocalizationCatalogError.unreadable(catalogPath)
        }
        return Set(strings.keys)
    }

    static func read(_ path: String) throws -> String {
        try String(contentsOf: RepoLayout.root.appendingPathComponent(path, isDirectory: false), encoding: .utf8)
    }
}

enum LocalizationCatalogError: Error {
    case unreadable(String)
}
