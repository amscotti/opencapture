import Foundation
import OCSettings
import Testing

@Suite struct NamingTemplateTests {
    private static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }

    private static func context() -> NamingContext {
        let calendar = calendar()
        let components = DateComponents(
            calendar: calendar, timeZone: calendar.timeZone,
            year: 2026, month: 10, day: 6, hour: 15, minute: 4, second: 5)
        let date = calendar.date(from: components) ?? Date()
        return NamingContext(date: date, counter: 7, appName: "Safari", windowTitle: "Docs", customText: "bug")
    }

    @Test func rendersDateAndTimeTokens() {
        let rendered = NamingTemplates.render("Shot {date} {time}", context: Self.context(), calendar: Self.calendar())
        #expect(rendered == "Shot 2026-10-06 15-04-05")
    }

    @Test func rendersTwelveHourAndUTCTokens() {
        let rendered = NamingTemplates.render(
            "{time12} {timeUTC} {month}", context: Self.context(), calendar: Self.calendar())
        #expect(rendered == "03-04-05-PM 19-04-05Z 10")
    }

    @Test func rendersTwelveHourMidnightAndNoonBoundaries() {
        let calendar = Self.calendar()
        let cases: [(hour: Int, expected: String)] = [
            (0, "12-00-00-AM 04-00-00Z"),
            (11, "11-00-00-AM 15-00-00Z"),
            (12, "12-00-00-PM 16-00-00Z"),
            (23, "11-00-00-PM 03-00-00Z"),
        ]
        for entry in cases {
            let components = DateComponents(
                calendar: calendar, timeZone: calendar.timeZone,
                year: 2026, month: 10, day: 6, hour: entry.hour, minute: 0, second: 0)
            let date = calendar.date(from: components) ?? Date()
            let rendered = NamingTemplates.render(
                "{time12} {timeUTC}", context: NamingContext(date: date), calendar: calendar)
            #expect(rendered == entry.expected)
        }
    }

    @Test func rendersCounterAppWindowAndText() {
        let rendered = NamingTemplates.render("{counter} {app} {window} {text}", context: Self.context())
        #expect(rendered == "7 Safari Docs bug")
    }

    @Test func unknownTokensStayLiteral() {
        #expect(NamingTemplates.render("Shot {bogus}", context: Self.context()) == "Shot {bogus}")
    }

    @Test func sanitizeBlocksPathEscape() {
        #expect(NamingTemplates.sanitize("../../etc") == "-..-etc")
        #expect(NamingTemplates.sanitize("a/b:c\\d") == "a-b-c-d")
        #expect(NamingTemplates.sanitize("  ...  ") == "Untitled")
        #expect(NamingTemplates.sanitize("ok name-1_2") == "ok name-1_2")
    }

    @Test func tokenValuesAreSanitized() {
        let context = NamingContext(date: Date(), counter: 1, appName: "a/b", windowTitle: "c:d", customText: "e/f")
        #expect(NamingTemplates.render("{app}-{window}-{text}", context: context) == "a-b-c-d-e-f")
    }
}

@Suite struct AfterCaptureRulesTests {
    @Test func planRunsSaveAndCopyAtMostOnce() {
        let plan = OutputPlan.plan(rules: AfterCaptureRules(autoSave: true, autoCopyImage: true))
        #expect(plan.save)
        #expect(plan.copyImage)
        let none = OutputPlan.plan(rules: AfterCaptureRules(autoSave: false, autoCopyImage: false))
        #expect(!none.save)
        #expect(!none.copyImage)
    }

    @Test func futureActionsRoundTripWithoutExecuting() throws {
        let rules = AfterCaptureRules(futureActions: ["pin": true])
        let data = try JSONEncoder().encode(rules)
        let decoded = try JSONDecoder().decode(AfterCaptureRules.self, from: data)
        #expect(decoded.futureActions == ["pin": true])
        #expect(decoded.autoSave)
    }
}

@Suite struct CapturePreferencesTests {
    @Test func webPIsUnavailable() {
        #expect(ExportImageFormat.webP.encoderAvailable == false)
        #expect(!ExportImageFormat.availableFormats.contains(.webP))
        #expect(ExportImageFormat.jpeg.fileExtension == "jpg")
        #expect(ExportImageFormat.jpeg.preservesTransparency == false)
    }

    @Test func fileExtensionRoundTripsEncodableFormats() {
        #expect(ExportImageFormat(fileExtension: "png") == .png)
        #expect(ExportImageFormat(fileExtension: "PNG") == .png)
        #expect(ExportImageFormat(fileExtension: "jpg") == .jpeg)
        #expect(ExportImageFormat(fileExtension: "jpeg") == .jpeg)
        #expect(ExportImageFormat(fileExtension: "heic") == .heic)
        #expect(ExportImageFormat(fileExtension: "webp") == nil)
        #expect(ExportImageFormat(fileExtension: "tiff") == nil)
        #expect(ExportImageFormat(fileExtension: "") == nil)
    }

    @Test func schemaV1PayloadMigratesWithDefaults() throws {
        let legacy =
            #"{"snapshot":{"schemaVersion":1,"launchAtLogin":true,"menuBarIconHidden":false,"soundsEnabled":false,"hasCompletedOnboarding":true,"hotkeys":{}}}"#
        let migrated = try SettingsMigration.migrate(Data(legacy.utf8))
        #expect(migrated.launchAtLogin)
        #expect(migrated.soundsEnabled == false)
        #expect(migrated.imageFormat == .png)
        #expect(migrated.namingTemplate == NamingTemplates.defaultTemplate)
        #expect(migrated.qaoCorner == .bottomRight)
        #expect(migrated.overlayDimOpacity == 0.45)
        #expect(migrated.qaoCardSize == .regular)
        #expect(migrated.schemaVersion == SettingsSchemaVersion.current)
    }

    @Test func screenshotsPaneResetLeavesOtherPanesAlone() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.imageFormat = .jpeg
        snapshot.qaoCorner = .topLeft
        snapshot.launchAtLogin = true
        snapshot.overlayDimOpacity = 0.6
        snapshot.qaoCardSize = .large
        let reset = SettingsPane.screenshots.reset(in: snapshot)
        #expect(reset.imageFormat == .png)
        #expect(reset.overlayDimOpacity == 0.45)
        #expect(reset.qaoCorner == .topLeft)
        #expect(reset.qaoCardSize == .large)
        #expect(reset.launchAtLogin)
        let qaoReset = SettingsPane.quickAccess.reset(in: snapshot)
        #expect(qaoReset.qaoCorner == .bottomRight)
        #expect(qaoReset.qaoCardSize == .regular)
        #expect(qaoReset.imageFormat == .jpeg)
        #expect(qaoReset.overlayDimOpacity == 0.6)
    }

    @Test func cardSizePanelWidthsAreOrdered() {
        #expect(QAOCardSize.compact.panelWidth < QAOCardSize.regular.panelWidth)
        #expect(QAOCardSize.regular.panelWidth < QAOCardSize.large.panelWidth)
        #expect(QAOCardSize.regular.panelWidth == 340)
    }
}
