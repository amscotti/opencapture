import Foundation
import Testing

@testable import OCCore
@testable import OCRecording
@testable import OCSettings
@testable import OCUIRecording

@Suite struct RecordingHUDFormatTests {
    @Test func elapsedFormatsMinutesAndHours() {
        #expect(RecordingHUDFormat.elapsed(0) == "0:00")
        #expect(RecordingHUDFormat.elapsed(65) == "1:05")
        #expect(RecordingHUDFormat.elapsed(3723) == "1:02:03")
    }
}

@Suite struct RecordingCatalogTests {
    @Test func catalogCoversEveryKey() throws {
        let url = try #require(
            OCUIRecordingBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in OCRecordingStrings.allKeys {
            #expect(strings[key] != nil, "missing catalog key \(key)")
        }
        #expect(Set(strings.keys) == Set(OCRecordingStrings.allKeys))
    }
}
