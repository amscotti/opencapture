import Foundation
import OCCore
import OCPlatform
import Testing

private let panes: Set<String> = [
    "general", "screenshots", "recording", "annotate", "background",
    "quickAccess", "shortcuts", "history", "advanced", "about",
]

private func parse(_ raw: String) -> Result<URLCommand, URLCommandError> {
    guard let url = URL(string: raw) else {
        return .failure(.unsupportedScheme(raw))
    }
    return URLCommandParser.parse(url, settingsPanes: panes)
}

private func expectFailure(_ raw: String, _ expected: URLCommandError) {
    let result = parse(raw)
    guard case .failure(let error) = result else {
        Issue.record("expected failure for \(raw)")
        return
    }
    #expect(error == expected)
}

@Suite struct URLCommandParserTests {
    @Test func captureParsesModesAndOutputActions() throws {
        let full = try parse("opencapture://capture?mode=area&copy=true&save=false").get()
        #expect(full == .capture(mode: .area, copy: true, save: false, region: nil, display: nil))
        let bare = try parse("opencapture://capture").get()
        #expect(bare == .capture(mode: nil, copy: nil, save: nil, region: nil, display: nil))
        let display = try parse("opencapture://capture?mode=display&display=1").get()
        #expect(display == .capture(mode: .display, copy: nil, save: nil, region: nil, display: 1))
    }

    @Test func captureRegionRequiresAreaAndCompleteGeometry() throws {
        let region = try parse("opencapture://capture?x=10&y=20&width=300&height=200").get()
        #expect(
            region
                == .capture(
                    mode: nil, copy: nil, save: nil,
                    region: URLCommand.Region(minX: 10, minY: 20, width: 300, height: 200), display: nil))
        expectFailure(
            "opencapture://capture?mode=window&x=1&y=2&width=3&height=4",
            .invalidValue(parameter: "mode", expected: "area when x/y/width/height are set"))
        expectFailure(
            "opencapture://capture?x=1&y=2",
            .invalidValue(parameter: "region", expected: "x, y, width, and height together"))
        expectFailure(
            "opencapture://capture?x=0&y=0&width=0&height=5",
            .invalidValue(parameter: "region", expected: "width and height >= 1"))
        let negativeOrigin = try parse("opencapture://capture?x=-100&y=-200&width=300&height=200").get()
        #expect(
            negativeOrigin
                == .capture(
                    mode: nil, copy: nil, save: nil,
                    region: URLCommand.Region(minX: -100, minY: -200, width: 300, height: 200), display: nil))
        expectFailure(
            "opencapture://capture?x=abc&y=0&width=5&height=5",
            .invalidValue(parameter: "x", expected: "integer"))
        expectFailure(
            "opencapture://capture?x=0&y=0&width=-5&height=5",
            .invalidValue(parameter: "width", expected: "integer >= 0"))
        expectFailure(
            "opencapture://capture?mode=area&display=1",
            .invalidValue(parameter: "mode", expected: "display when display is set"))
        expectFailure(
            "opencapture://capture?x=0&y=0&width=5&height=5&display=1",
            .invalidValue(parameter: "display", expected: "region or display, not both"))
    }

    @Test func simpleCommandsParse() throws {
        #expect(try parse("opencapture://aio").get() == .allInOne)
        #expect(try parse("opencapture://settings").get() == .settings(pane: nil))
        #expect(try parse("opencapture://settings?pane=history").get() == .settings(pane: "history"))
        #expect(
            try parse("opencapture://desktop?enabled=false").get() == .desktop(enabled: false))
        #expect(
            try parse("opencapture://scroll?mode=auto&direction=horizontal&speed=2").get()
                == .scroll(mode: .auto, direction: .horizontal, speed: 2))
        #expect(try parse("opencapture://history").get() == .history(action: .open))
    }

    @Test func annotatePinAndOCRFileForms() throws {
        let annotate = try parse("opencapture://annotate?file=/tmp/a.png").get()
        #expect(
            annotate
                == .annotate(
                    file: URLLocalFile(url: URL(fileURLWithPath: "/tmp/a.png")), clipboard: false))
        let project = try parse("opencapture://annotate?file=/tmp/a.ocproj").get()
        guard case .annotate(let file, _) = project, file != nil else {
            Issue.record("expected annotate with project file")
            return
        }
        #expect(
            try parse("opencapture://annotate?clipboard=true").get()
                == .annotate(
                    file: nil, clipboard: true))
        #expect(
            try parse("opencapture://ocr?source=file&file=file:///tmp/a.jpg").get()
                == .ocr(source: .file(URLLocalFile(url: URL(fileURLWithPath: "/tmp/a.jpg")))))
    }

    @Test func historyRestoreNeedsUUID() throws {
        let id = UUID()
        #expect(
            try parse("opencapture://history?action=restore&id=\(id.uuidString)").get()
                == .history(action: .restore(id: id)))
        expectFailure(
            "opencapture://history?action=restore&id=nope",
            .invalidValue(parameter: "id", expected: "history entry UUID"))
    }

    @Test func recordParsesForUnavailableDispatch() throws {
        #expect(try parse("opencapture://record?mode=display").get() == .record(mode: .display, gif: false))
        #expect(
            try parse("opencapture://record?mode=area&gif=true").get() == .record(mode: .area, gif: true))
    }

    @Test func unknownCommandsAndParametersReject() {
        expectFailure("opencapture://teleport", .unknownCommand("teleport"))
        expectFailure("opencapture:///capture", .missingCommand)
        expectFailure(
            "opencapture://capture?mode=area&mode=window", .duplicateParameter("mode"))
        expectFailure(
            "opencapture://aio?mode=area",
            .unknownParameter(command: "aio", parameter: "mode"))
        expectFailure(
            "opencapture://scroll?speed=99",
            .invalidValue(parameter: "speed", expected: "0.5–4.0"))
        expectFailure(
            "opencapture://settings?pane=teleport",
            .invalidValue(parameter: "pane", expected: "known settings pane"))
        expectFailure(
            "opencapture://annotate",
            .invalidValue(parameter: "file", expected: "file path or clipboard=true"))
    }

    @Test func remoteAndRelativeFilesRefuse() {
        expectFailure(
            "opencapture://pin?file=https://example.com/a.png",
            .remoteFileRefused("https://example.com/a.png"))
        expectFailure(
            "opencapture://pin?file=relative/a.png",
            .invalidValue(parameter: "file", expected: "absolute local path"))
        expectFailure(
            "opencapture://pin?file=/tmp/a.exe",
            .unsupportedFileType("exe"))
        expectFailure(
            "opencapture://pin?file=/tmp/a.ocproj",
            .unsupportedFileType("ocproj"))
    }

    @Test func foreignSchemeRefuses() {
        expectFailure("https://example.com/capture", .unsupportedScheme("https"))
    }

    @Test func failuresMapToStableErrorCode() {
        let result = parse("opencapture://teleport")
        guard case .failure(let error) = result else {
            Issue.record("expected failure")
            return
        }
        #expect(error.ocError.code == .urlCommandInvalid)
    }
}

@Suite struct PrintPagePlanTests {
    @Test func smallImageFitsOnePage() throws {
        let pages = try PrintPagePlan.plan(pixelWidth: 800, pixelHeight: 600)
        #expect(pages.count == 1)
        #expect(pages[0].sourceRect == CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    @Test func scrollingCapturePaginatesWithOverlap() throws {
        // The committed fixture: a 1200×8000 capture on the default spec.
        let pages = try PrintPagePlan.plan(pixelWidth: 1200, pixelHeight: 8000)
        // Content 540×720pt; scale 0.45; scaled height 3600pt; stride
        // 696pt → ceil((3600 − 24) / 696) = 6 pages.
        #expect(pages.count == 6)
        // Union covers the full height with no gaps.
        var covered = 0
        for page in pages {
            #expect(page.sourceRect.minX == 0)
            #expect(page.sourceRect.width == 1200)
            covered = max(covered, Int(page.sourceRect.maxY))
        }
        #expect(covered == 8000)
        #expect(pages[0].sourceRect.minY == 0)
        // Adjacent pages overlap (continuity across the sheet break).
        for pair in zip(pages, pages.dropFirst()) {
            #expect(pair.1.sourceRect.minY < pair.0.sourceRect.maxY)
        }
        // Every crop stays inside the source image.
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 8000)
        for page in pages {
            #expect(bounds.contains(page.sourceRect))
        }
    }

    @Test func emptyImageAndBadSpecThrowPrintFailed() throws {
        #expect(throws: OCError.self) {
            _ = try PrintPagePlan.plan(pixelWidth: 0, pixelHeight: 10)
        }
        var spec = PrintPageSpec.default
        spec.overlapPoints = spec.contentHeight
        do {
            _ = try PrintPagePlan.plan(pixelWidth: 100, pixelHeight: 100, spec: spec)
            Issue.record("expected printFailed for a degenerate spec")
        } catch let error as OCError {
            #expect(error.code == .printFailed)
        }
    }
}

@Suite struct ServicesPayloadTests {
    @Test func fileValidationKeepsLocalImagesOnly() {
        let kept = ServicesPayload.validateFiles([
            URL(fileURLWithPath: "/tmp/a.png"),
            URL(fileURLWithPath: "/tmp/b.JPG"),
            URL(fileURLWithPath: "/tmp/c.txt"),
            URL(string: "https://example.com/d.png")!,
        ])
        #expect(kept.map { $0.lastPathComponent } == ["a.png", "b.JPG"])
    }
}
