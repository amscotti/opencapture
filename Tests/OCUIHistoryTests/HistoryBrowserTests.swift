import AppKit
import Foundation
import OCCore
import OCHistory
import OCUIHistory
import Testing

/// MainActor-confined call recorder for @Sendable action closures.
private final class RenameRecorder: @unchecked Sendable {
    var renamed: [(HistoryEntry, String)] = []
}

private final class RefreshCounter: @unchecked Sendable {
    var didReload = false
}

private func entry(
    name: String, kind: HistoryItemKind = .screenshot, capturedAt: Date = Date()
) -> HistoryEntry {
    HistoryEntry(
        capturedAt: capturedAt, kind: kind, displayName: name, filename: "\(name).png",
        byteCount: 10, pixelWidth: 64, pixelHeight: 48,
        originalRelativePath: "originals/original.png")
}

@Suite struct HistoryBrowserModelTests {
    @Test func filterMatchesKinds() {
        let entries = [
            entry(name: "a", kind: .screenshot),
            entry(name: "b", kind: .scroll),
            entry(name: "c", kind: .importImage),
            entry(name: "d", kind: .project),
            entry(name: "e", kind: .recording),
        ]
        #expect(entries.filter { HistoryFilterKind.screenshots.matches($0) }.map { $0.displayName } == ["a"])
        #expect(entries.filter { HistoryFilterKind.scrolls.matches($0) }.map { $0.displayName } == ["b"])
        #expect(entries.filter { HistoryFilterKind.imports.matches($0) }.map { $0.displayName } == ["c"])
        #expect(entries.filter { HistoryFilterKind.projects.matches($0) }.map { $0.displayName } == ["d"])
        #expect(entries.filter { HistoryFilterKind.recordings.matches($0) }.map { $0.displayName } == ["e"])
        #expect(entries.filter { HistoryFilterKind.all.matches($0) }.count == 5)
    }

    @Test func durationFormatsMinutesAndHours() {
        #expect(HistoryFormat.duration(0) == "0:00")
        #expect(HistoryFormat.duration(75) == "1:15")
        #expect(HistoryFormat.duration(3723) == "1:02:03")
    }

    @Test func sectionsGroupTodayYesterdayAndDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let old = try #require(calendar.date(byAdding: .day, value: -9, to: now))
        let sections = HistorySections.group(
            [
                entry(name: "a", capturedAt: now), entry(name: "b", capturedAt: yesterday),
                entry(name: "c", capturedAt: old),
            ], calendar: calendar, now: now)
        #expect(sections.count == 3)
        #expect(sections[0].entries.map { $0.displayName } == ["a"])
        #expect(sections[1].entries.map { $0.displayName } == ["b"])
        #expect(sections[2].entries.map { $0.displayName } == ["c"])
    }

    @Test @MainActor func selectionClickCommandAndShift() {
        let model = HistoryBrowserModel()
        let entries = [entry(name: "a"), entry(name: "b"), entry(name: "c")]
        model.entries = entries
        let ids = entries.map { $0.id }
        model.select(id: ids[0], commandHeld: false, shiftHeld: false)
        #expect(model.selection == [ids[0]])
        model.select(id: ids[2], commandHeld: true, shiftHeld: false)
        #expect(model.selection == [ids[0], ids[2]])
        model.select(id: ids[0], commandHeld: false, shiftHeld: false)
        model.select(id: ids[2], commandHeld: false, shiftHeld: true)
        #expect(model.selection == Set(ids))
    }

    @Test @MainActor func neighborStepsAcrossFilteredOrder() {
        let model = HistoryBrowserModel()
        let entries = [
            entry(name: "a", kind: .screenshot), entry(name: "b", kind: .scroll),
            entry(name: "c", kind: .screenshot),
        ]
        model.entries = entries
        model.filter = .screenshots
        let ids = [entries[0].id, entries[2].id]
        #expect(model.neighborID(of: ids[0], offsetBy: 1) == ids[1])
        #expect(model.neighborID(of: ids[1], offsetBy: -1) == ids[0])
        #expect(model.neighborID(of: ids[0], offsetBy: -1) == nil)
        #expect(model.neighborID(of: ids[1], offsetBy: 1) == nil)
        #expect(model.neighborID(of: UUID(), offsetBy: 1) == nil)
    }

    @Test @MainActor func primaryActionOpensMoviesAndAnnotatesImages() {
        final class Calls: @unchecked Sendable {
            var annotated: [UUID] = []
            var opened: [UUID] = []
        }
        let calls = Calls()
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                annotate: { calls.annotated.append($0.id) },
                openMovie: { calls.opened.append($0.id) }
            ))
        let movie = entry(name: "clip", kind: .recording)
        let shot = entry(name: "shot", kind: .screenshot)
        model.primaryAction(for: movie)
        model.primaryAction(for: shot)
        #expect(calls.opened == [movie.id])
        #expect(calls.annotated == [shot.id])
    }

    @Test @MainActor func renameCommitClearsEditingState() {
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                rename: { _, _ in }
            ))
        let target = entry(name: "old")
        model.entries = [target]
        model.beginRename(target)
        #expect(model.renamingID == target.id)
        #expect(model.renameText == "old")
        model.renameText = "new"
        model.commitRename()
        #expect(model.renamingID == nil)
    }

    @Test @MainActor func commitRenameTrimsWhitespaceAndRefreshes() async {
        let recorder = RenameRecorder()
        let refreshed = RefreshCounter()
        let target = entry(name: "old")
        let renamedEntry = entry(name: "new")
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                reload: {
                    refreshed.didReload = true
                    return [renamedEntry]
                },
                rename: { entry, name in
                    recorder.renamed.append((entry, name))
                }
            ))
        model.entries = [target]
        model.beginRename(target)
        model.renameText = "  new \n"
        model.commitRename()
        #expect(model.renamingID == nil)
        for _ in 0..<100
        where recorder.renamed.isEmpty || !refreshed.didReload || model.entries.first?.displayName != "new" {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(recorder.renamed.count == 1)
        #expect(recorder.renamed.first?.0.id == target.id)
        #expect(recorder.renamed.first?.1 == "new")
        #expect(refreshed.didReload)
        #expect(model.entries.first?.displayName == "new")
    }

    @Test @MainActor func renameIgnoresEmptyAndUnchanged() {
        let recorder = RenameRecorder()
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                rename: { recorder.renamed.append(($0, $1)) }
            ))
        let target = entry(name: "old")
        model.entries = [target]
        model.beginRename(target)
        model.renameText = "   "
        model.commitRename()
        #expect(model.renamingID == nil)
        model.beginRename(target)
        model.renameText = "old"
        model.commitRename()
        #expect(model.renamingID == nil)
        // Neither commit dispatched: the guard returns before the task.
        #expect(recorder.renamed.isEmpty)
    }

    @Test @MainActor func refreshPrunesStaleSelection() async {
        let kept = entry(name: "kept")
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                reload: { [kept] }
            ))
        model.entries = [kept, entry(name: "gone")]
        model.selection = Set(model.entries.map { $0.id })
        await model.refresh()
        #expect(model.entries.map { $0.displayName } == ["kept"])
        #expect(model.selection == [kept.id])
        #expect(model.storage.itemCount == 1)
        #expect(model.storage.totalBytes == kept.byteCount)
    }

    @Test @MainActor func refreshUsesLoadStorageAndClearsCacheAndRename() async {
        let report = HistoryStorageReport(itemCount: 3, totalBytes: 9876, oldestCapturedAt: Date())
        let item = entry(name: "studio-cut", kind: .studio)
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(
                reload: { [item] },
                loadThumbnail: { _ in
                    await MainActor.run { NSImage(size: NSSize(width: 8, height: 8)) }
                },
                loadStorage: { report }
            ))
        model.beginRename(item)
        #expect(model.renamingID == item.id)
        model.cancelRename()
        #expect(model.renamingID == nil && model.renameText.isEmpty)
        await model.refresh()
        #expect(model.storage == report)
        #expect(HistoryFilterKind.studios.matches(item))
        await model.loadThumbnail(id: item.id)
        #expect(model.thumbnails[item.id] != nil)
        model.clearThumbnailCache()
        #expect(model.thumbnails.isEmpty)
    }

    @Test func sectionsAssignUniqueIDs() {
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let sections = HistorySections.group([
            entry(name: "a", capturedAt: baseDate),
            entry(name: "b", capturedAt: baseDate.addingTimeInterval(-86_400 * 10)),
        ])
        #expect(Set(sections.map(\.id)).count == sections.count)
    }

    @Test func catalogCoversEveryKey() throws {
        let url = try #require(OCUIHistoryBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in HistoryStrings.allKeys {
            let entry = try #require(strings[key] as? [String: Any], "missing catalog key \(key)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            let english = try #require(localizations["en"] as? [String: Any])
            let unit = try #require(english["stringUnit"] as? [String: Any])
            #expect((unit["value"] as? String)?.isEmpty == false)
        }
        // No orphan keys: the catalog holds exactly the referenced set.
        #expect(Set(strings.keys) == Set(HistoryStrings.allKeys))
    }
}
