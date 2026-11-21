import Foundation
import Testing

/// Services declared in `App/DocumentTypes.plist` must route to selectors
/// the services provider actually implements. `NSMessage` names the
/// selector invoked on `NSApp.servicesProvider`; a mismatch means the
/// Finder service silently does nothing.
@Suite struct ServicesContractTests {
    private struct PlistLoader {
        static func declaredServiceMessages() throws -> [String] {
            let url = RepoLayout.root.appendingPathComponent("App/DocumentTypes.plist", isDirectory: false)
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let top = plist as? [String: Any],
                let services = top["NSServices"] as? [[String: Any]]
            else {
                return []
            }
            return services.compactMap { $0["NSMessage"] as? String }
        }

        static func providerSource() throws -> String {
            let url = RepoLayout.root.appendingPathComponent("App/ServiceHandlers.swift", isDirectory: false)
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    @Test func everyDeclaredServiceMessageMatchesAProviderSelector() throws {
        let messages = try PlistLoader.declaredServiceMessages()
        #expect(!messages.isEmpty, "DocumentTypes.plist declares no services")
        let provider = try PlistLoader.providerSource()
        for message in messages {
            #expect(
                provider.contains("func \(message)("),
                "NSMessage \(message) has no matching @objc selector in ServiceHandlers")
        }
    }

    @Test func fileServicesDeclareSupportedImageTypes() throws {
        let url = RepoLayout.root.appendingPathComponent("App/DocumentTypes.plist", isDirectory: false)
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let services = try #require(plist?["NSServices"] as? [[String: Any]])
        for service in services {
            let sendTypes = service["NSSendTypes"] as? [String] ?? []
            if sendTypes.contains("NSFilenamesPboardType") {
                let fileTypes = service["NSSendFileTypes"] as? [String] ?? []
                #expect(fileTypes.contains("public.image"), "File service must restrict NSSendFileTypes")
            }
        }
    }
}

@Suite struct MenuContractTests {
    @Test func editUndoRedoAndSaveAsSelectorsMatchEditorResponder() throws {
        let appMenuURL = RepoLayout.root.appendingPathComponent("App/AppMenu.swift", isDirectory: false)
        let appMenu = try String(contentsOf: appMenuURL, encoding: .utf8)
        #expect(appMenu.contains("Selector((\"undo:\"))"))
        #expect(appMenu.contains("Selector((\"redo:\"))"))
        #expect(appMenu.contains("EditorProjectActions.saveEditorProjectAs(_:)"))

        let shortcutsURL = RepoLayout.root.appendingPathComponent(
            "Sources/OCUIEditor/EditorWindowShortcuts.swift", isDirectory: false)
        let shortcuts = try String(contentsOf: shortcutsURL, encoding: .utf8)
        #expect(shortcuts.contains("@IBAction func undo(_"))
        #expect(shortcuts.contains("@IBAction func redo(_"))
        #expect(shortcuts.contains("@IBAction func saveEditorProjectAs(_"))
    }
}
