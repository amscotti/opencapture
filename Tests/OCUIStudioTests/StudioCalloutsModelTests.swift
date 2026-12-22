import Foundation
import OCRecording
import OCStudio
import Testing

@testable import OCUIStudio

@Suite struct StudioCalloutsModelTests {
    @MainActor
    private func makeModel() -> StudioDocumentModel {
        let doc = StudioProjectDocument(
            source: StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 1280, height: 720, duration: 10, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 10)])
        return StudioDocumentModel(
            document: doc,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            capabilities: StudioCapabilities(
                hasJournal: true, hasCamera: false, hasMic: false, hasSystemAudio: false, hasMixedAudio: false))
    }

    @Test @MainActor func addUpdateRemoveClearUndoRedo() {
        let model = makeModel()
        model.playhead = 1.5

        let added = model.addCallout(kind: .text)
        #expect(model.document.callouts.count == 1)
        #expect(model.selectedCalloutID == added.id)
        #expect(abs(added.startTime - 1.5) < 0.001)
        #expect(abs(added.endTime - 4.5) < 0.001)

        var edited = added
        edited.text = "2x speed"
        edited.color = .coral
        model.updateCallout(edited)
        #expect(model.document.callouts.first?.text == "2x speed")

        model.undo()
        #expect(model.document.callouts.first?.text == StudioStrings.calloutsDefaultNote)

        model.redo()
        #expect(model.document.callouts.first?.text == "2x speed")

        model.removeCallout(id: added.id)
        #expect(model.document.callouts.isEmpty)

        model.undo()
        #expect(model.document.callouts.count == 1)

        model.clearCallouts()
        #expect(model.document.callouts.isEmpty)

        model.undo()
        #expect(model.document.callouts.count == 1)
    }

    @Test @MainActor func calloutInspectorSectionAndStringsPresent() throws {
        #expect(StudioInspectorSection.allCases.contains(.callouts))
        #expect(!StudioInspectorSection.callouts.title.isEmpty)
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/OCUIStudio/Resources/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: Any])
        for key in StudioStrings.allKeys {
            let entry = try #require(strings[key] as? [String: Any], "Missing catalog entry for \(key)")
            let locs = try #require(entry["localizations"] as? [String: Any])
            let en = try #require(locs["en"] as? [String: Any])
            let unit = try #require(en["stringUnit"] as? [String: Any])
            let value = try #require(unit["value"] as? String)
            #expect(!value.isEmpty, "Empty English value for \(key)")
        }
    }
}
