import Foundation
import OCHistory
import OCUIHistory
import Testing

@Suite @MainActor struct HistoryMetadataSearchTests {
    private func entry(name: String, app: String? = nil, kind: HistoryItemKind = .screenshot) -> HistoryEntry {
        HistoryEntry(
            kind: kind, displayName: name, filename: name + ".png", sourceApp: app,
            byteCount: 4, pixelWidth: 2, pixelHeight: 2, originalRelativePath: "originals/original.png")
    }

    @Test func namesAndAppsAreSearchableWithoutCapturedText() {
        let model = HistoryBrowserModel()
        let resume = entry(name: "Résumé desktop", app: "Safari")
        let code = entry(name: "Source code", app: "Terminal", kind: .scroll)
        model.entries = [resume, code]
        model.searchText = "resume"
        #expect(model.filteredEntries.map(\.id) == [resume.id])
        model.searchText = "  TERMINAL  "
        #expect(model.filteredEntries.map(\.id) == [code.id])
        model.filter = .screenshots
        #expect(model.filteredEntries.isEmpty)
    }

    @Test func filteringClearsHiddenSelectionsBeforeDestructiveActions() {
        let model = HistoryBrowserModel()
        let first = entry(name: "first")
        let second = entry(name: "second", kind: .recording)
        model.entries = [first, second]
        model.select(id: first.id, commandHeld: false, shiftHeld: false)
        model.searchText = "second"
        #expect(model.selection.isEmpty)
        #expect(model.selectedEntries.isEmpty, "HIST-03: do not delete an invisible old selection")
    }

    @Test func metadataBeyondFiveThousandRowsIsStillSearchable() {
        let model = HistoryBrowserModel()
        model.entries = (0...5000).map { entry(name: "capture-\($0)") }
        model.searchText = "capture-5000"
        #expect(model.filteredEntries.count == 1)
        #expect(model.filteredEntries.first?.displayName == "capture-5000")
    }

    @Test func shiftRangeUsesTheLastClickRatherThanSetIterationOrder() {
        let model = HistoryBrowserModel()
        model.entries = (0..<5).map { entry(name: "capture-\($0)") }
        let ids = model.entries.map(\.id)
        model.select(id: ids[1], commandHeld: false, shiftHeld: false)
        model.select(id: ids[3], commandHeld: true, shiftHeld: false)
        model.select(id: ids[4], commandHeld: false, shiftHeld: true)
        #expect(model.selection == [ids[3], ids[4]])
    }
}
