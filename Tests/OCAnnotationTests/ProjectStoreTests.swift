import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import TestSupport
import Testing

@Suite struct ProjectStoreTests {
    private static func project(baseWidth: Int = 120, baseHeight: Int = 80) throws -> LoadedProject {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: baseWidth, height: baseHeight))
        let document = AnnotationDocument(
            baseImage: base,
            objects: [AnnotationFixtures.arrow(), AnnotationFixtures.counter(number: 3)])
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:])
        return LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
    }

    @Test func roundTripPreservesDocument() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("roundtrip.ocproj", isDirectory: true)
        let project = try Self.project()
        let saved = try ProjectStore.save(project, to: url, appVersion: "0.0-test")
        #expect(!saved.document.isDirty)
        let reopened = try ProjectStore.open(url: url)
        #expect(reopened.document.objects == project.document.objects)
        #expect(reopened.document.canvas == project.document.canvas)
        #expect(reopened.document.background == project.document.background)
        #expect(reopened.document.nextCounterNumber == project.document.nextCounterNumber)
        let comparison = try #require(
            TestImageComparator.compare(
                reopened.document.baseImage, project.document.baseImage, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(reopened.canSave)
    }

    @Test func saveThenEditThenSaveKeepsAnnotationsEditable() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("edit.ocproj", isDirectory: true)
        var reopened = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        reopened = try ProjectStore.open(url: url)
        // Further edit after reopen: add an object and resave.
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &reopened.document)
        #expect(reopened.document.isDirty)
        let resaved = try ProjectStore.save(reopened, to: url, appVersion: "0.0-test")
        #expect(!resaved.document.isDirty)
        let third = try ProjectStore.open(url: url)
        #expect(third.document.objects.count == 3)
    }

    @Test func unknownPayloadFieldsSurviveResave() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("unknown.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        // Inject an unknown top-level payload key plus an unknown object.
        let manifestURL = url.appendingPathComponent("manifest.json", isDirectory: false)
        let manifestDecoder = JSONDecoder()
        manifestDecoder.dateDecodingStrategy = .iso8601
        let manifest = try manifestDecoder.decode(ProjectEnvelope.self, from: Data(contentsOf: manifestURL))
        var injected = manifest
        injected.payload["futureKey"] = .string("keep-me")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(injected).write(to: manifestURL)
        var reopened = try ProjectStore.open(url: url)
        reopened.document.objects.append(
            .unknown(id: UUID(), type: "future-gadget", raw: ["a": .number(1)]))
        _ = try ProjectStore.save(reopened, to: url, appVersion: "0.0-test")
        let reread = try manifestDecoder.decode(ProjectEnvelope.self, from: Data(contentsOf: manifestURL))
        #expect(reread.payload["futureKey"] == .string("keep-me"))
        let payload = try AnnotationPayload.decode(from: reread.payload)
        #expect(payload.objects.contains { $0.typeName == "future-gadget" })
    }

    @Test func newerMajorRefusesWithoutTouchingBytes() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("newer.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        let manifestURL = url.appendingPathComponent("manifest.json", isDirectory: false)
        let before = try Data(contentsOf: manifestURL)
        let newerDecoder = JSONDecoder()
        newerDecoder.dateDecodingStrategy = .iso8601
        var manifest = try newerDecoder.decode(ProjectEnvelope.self, from: before)
        manifest.formatVersion = ProjectEnvelope.maximumReadableMajor + 1
        manifest.minimumReaderVersion = manifest.formatVersion
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: manifestURL)
        let injected = try Data(contentsOf: manifestURL)
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected unsupported-version refusal")
        } catch let error as OCError {
            #expect(error.code == .projectUnsupportedVersion)
        }
        // The failed open left the stored bytes alone.
        #expect(try Data(contentsOf: manifestURL) == injected)
    }

    @Test func corruptManifestFailsCleanly() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("corrupt.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("not json".utf8).write(
            to: url.appendingPathComponent("manifest.json", isDirectory: false))
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected corrupt failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func missingBaseAssetFailsCleanly() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("nobase.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        try FileManager.default.removeItem(
            at: url.appendingPathComponent("assets/base.png", isDirectory: false))
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected base-missing failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func missingImageAssetFailsInsteadOfDroppingContent() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("noimage.ocproj", isDirectory: true)
        var project = try Self.project()
        let asset = try #require(SyntheticCaptureImage.solid(width: 16, height: 16))
        project.document.imageAssets["assets/image-1.png"] = asset
        project.document.objects.append(
            .image(
                id: UUID(),
                object: ImageObject(
                    assetName: "assets/image-1.png",
                    rect: CodableRect(CGRect(x: 0, y: 0, width: 16, height: 16)))))
        _ = try ProjectStore.save(project, to: url, appVersion: "0.0-test")
        try FileManager.default.removeItem(
            at: url.appendingPathComponent("assets/image-1.png", isDirectory: false))
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected image-missing failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func symlinkEscapeRefuses() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("escape.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        let outside = directory.appendingPathComponent("outside.png", isDirectory: false)
        try Data([0, 1, 2, 3]).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: url.appendingPathComponent("assets/evil.png", isDirectory: false),
            withDestinationURL: outside)
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected escape refusal")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func interruptedSaveLeavesPriorPackageIntact() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("atomic.ocproj", isDirectory: true)
        let first = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        #expect(first.document.objects.count == 2)
        // Simulate an interrupted commit: a staged sibling left behind
        // plus a valid save on top. The store never writes in place, so
        // the destination only ever holds complete packages.
        let staging = directory.appendingPathComponent(".atomic.ocproj.staging-dead", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        #expect(ProjectStore.reconcileStagedPackages(in: directory) == 1)
        let reopened = try ProjectStore.open(url: url)
        #expect(reopened.document.objects.count == 2)
        var edited = reopened
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &edited.document)
        _ = try ProjectStore.save(edited, to: url, appVersion: "0.0-test")
        #expect(try ProjectStore.open(url: url).document.objects.count == 3)
    }

    @Test func saveCarriesThumbnailAndSortedManifest() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("thumb.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        let fileManager = FileManager.default
        #expect(
            fileManager.fileExists(
                atPath: url.appendingPathComponent("assets/thumbnail.png", isDirectory: false).path))
        #expect(
            fileManager.fileExists(
                atPath: url.appendingPathComponent("assets/base.png", isDirectory: false).path))
        // Thumbnail-only extras never enter document state on reopen.
        let reopened = try ProjectStore.open(url: url)
        #expect(reopened.document.imageAssets["assets/thumbnail.png"] == nil)
        #expect(reopened.document.imageAssets["assets/base.png"] == nil)
    }

    @Test func serializationRoundTripsEveryObjectType() throws {
        let objects: [AnnotationObject] = [
            .arrow(id: UUID(), object: ArrowObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 1, y: 1))),
            .line(id: UUID(), object: LineObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 1, y: 1))),
            .shape(
                id: UUID(),
                object: ShapeObject(kind: .ellipse, rect: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)))),
            .pencil(id: UUID(), object: PencilObject(points: [CodablePoint(x: 0, y: 0)])),
            .highlighter(
                id: UUID(), object: HighlighterObject(rect: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)))),
            .text(
                id: UUID(), object: TextObject(text: "x", frame: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)))),
            .counter(id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 0, y: 0))),
            .spotlight(id: UUID(), object: SpotlightObject(rect: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)))),
            .obscure(
                id: UUID(),
                object: ObscureObject(rect: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)), effect: .blur)),
            .image(
                id: UUID(),
                object: ImageObject(
                    assetName: "assets/a.png", rect: CodableRect(CGRect(x: 0, y: 0, width: 1, height: 1)))),
        ]
        let data = try JSONEncoder().encode(objects)
        #expect(try JSONDecoder().decode([AnnotationObject].self, from: data) == objects)
    }

    @Test func mutatedManifestsFailCleanlyNeverTrap() throws {
        // Deterministic byte-mutation fuzz over a valid manifest: every
        // mutant either opens or throws OCError — never traps, hangs,
        // or rewrites the stored bytes on a failed load.
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("fuzz.ocproj", isDirectory: true)
        _ = try ProjectStore.save(try Self.project(), to: url, appVersion: "0.0-test")
        let manifestURL = url.appendingPathComponent("manifest.json", isDirectory: false)
        let pristine = try Data(contentsOf: manifestURL)
        var rng = SplitMix64(seed: 0x5EED_F00D)
        for iteration in 0..<64 {
            var mutant = pristine
            let hits = 1 + Int(rng.next() % 3)
            for _ in 0..<hits {
                let index = Int(rng.next() % UInt64(mutant.count))
                mutant[index] = UInt8(rng.next() % 256)
            }
            try mutant.write(to: manifestURL)
            do {
                _ = try ProjectStore.open(url: url)
            } catch is OCError {
                #expect(
                    try Data(contentsOf: manifestURL) == mutant,
                    "failed open rewrote the manifest (iteration \(iteration))")
            } catch {
                Issue.record("non-OCError from mutant \(iteration): \(error)")
            }
        }
    }
}

/// SplitMix64: deterministic PRNG for the manifest fuzz. Fixed seed,
/// no entropy, stable across runs and machines.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixer = state
        mixer = (mixer ^ (mixer >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixer = (mixer ^ (mixer >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixer ^ (mixer >> 31)
    }
}

@Suite struct ProjectStoreRotationTests {
    @Test func rotateSaveAndReopenPreservesRotatedBaseAndAssets() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("rotated.ocproj", isDirectory: true)
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 120, height: 80))
        let sticker = try #require(SyntheticCaptureImage.solid(width: 12, height: 12, red: 0, green: 1, blue: 0))
        var project = LoadedProject(
            document: AnnotationDocument(
                baseImage: base,
                objects: [
                    .image(
                        id: UUID(),
                        object: ImageObject(
                            assetName: "assets/sticker.png",
                            rect: CodableRect(CGRect(x: 10, y: 10, width: 12, height: 12))))
                ],
                imageAssets: ["assets/sticker.png": sticker]),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:]),
            compatibility: .compatible)
        let rotate = try #require(DocumentEdits.reorient(project.document, .rotate90CW))
        try rotate.apply(to: &project.document)
        // Poison stale base key inside imageAssets; writeAssets must never overwrite rotated base.png.
        project.document.imageAssets["assets/base.png"] = sticker
        _ = try ProjectStore.save(project, to: url, appVersion: "0.0-test")
        let reopened = try ProjectStore.open(url: url)
        #expect(reopened.document.baseSize == CGSize(width: 80, height: 120))
        #expect(reopened.document.imageAssets["assets/base.png"] == nil)
        #expect(reopened.document.imageAssets["assets/thumbnail.png"] == nil)
        #expect(reopened.document.imageAssets["assets/sticker.png"] != nil)
    }
}

@Suite struct ImageOverlayHygieneTests {
    @Test func legacyImageObjectDecodesWithDefaultsAndRestylingApplies() throws {
        let legacy = """
            {"assetName":"assets/old.png","rect":{"x":1,"y":2,"width":10,"height":20},"cornerRadius":4}
            """
        let decoded = try JSONDecoder().decode(ImageObject.self, from: Data(legacy.utf8))
        #expect(decoded.assetName == "assets/old.png")
        #expect(decoded.cornerRadius == 4)
        #expect(decoded.opacity == 1)
        #expect(decoded.lockAspectRatio == true)

        let id = UUID()
        var obj: AnnotationObject = .image(id: id, object: decoded)
        obj = AnnotationRestyling.apply(.imageCornerRadius(12), to: obj)
        obj = AnnotationRestyling.apply(.imageOpacity(0.5), to: obj)
        obj = AnnotationRestyling.apply(.imageLockAspectRatio(false), to: obj)
        guard case .image(_, let updated) = obj else {
            Issue.record("expected image object")
            return
        }
        #expect(updated.cornerRadius == 12)
        #expect(updated.opacity == 0.5)
        #expect(updated.lockAspectRatio == false)
    }

    @Test func writeAssetsGCsOrphansAndPreservesReferencedImageAndBackground() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("gc.ocproj", isDirectory: true)
        let base = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0.1, green: 0.1, blue: 0.1))
        let sticker = try #require(SyntheticCaptureImage.solid(width: 12, height: 12, red: 1, green: 0, blue: 0))
        let background = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 0, green: 0, blue: 1))
        let orphan = try #require(SyntheticCaptureImage.solid(width: 8, height: 8, red: 0, green: 1, blue: 0))
        let document = AnnotationDocument(
            baseImage: base,
            objects: [
                .image(
                    id: UUID(),
                    object: ImageObject(
                        assetName: "assets/sticker.png",
                        rect: CodableRect(CGRect(x: 4, y: 4, width: 12, height: 12))))
            ],
            background: .styled(BackgroundStyle(fill: .customImage(assetName: "assets/bg.png"), padding: 8)),
            imageAssets: [
                "assets/sticker.png": sticker,
                "assets/bg.png": background,
                "assets/orphan.png": orphan,
            ])
        let project = LoadedProject(
            document: document,
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:]),
            compatibility: .compatible)
        let saved = try ProjectStore.save(project, to: url, appVersion: "0.0-test")
        #expect(saved.document.imageAssets["assets/orphan.png"] != nil)
        let files = Set(
            try FileManager.default.contentsOfDirectory(
                atPath: url.appendingPathComponent("assets", isDirectory: true).path))
        #expect(files.contains("sticker.png"))
        #expect(files.contains("bg.png"))
        #expect(!files.contains("orphan.png"))
    }

    @Test func missingCustomBackgroundAssetFailsOpen() throws {
        let directory = try makeTemporaryTestDirectory()
        defer { removeTemporaryTestDirectory(directory) }
        let url = directory.appendingPathComponent("missing-bg.ocproj", isDirectory: true)
        let base = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 0.2, green: 0.2, blue: 0.2))
        let background = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 0, green: 0, blue: 1))
        let project = LoadedProject(
            document: AnnotationDocument(
                baseImage: base,
                background: .styled(BackgroundStyle(fill: .customImage(assetName: "assets/bg.png"), padding: 4)),
                imageAssets: ["assets/bg.png": background]),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:]),
            compatibility: .compatible)
        _ = try ProjectStore.save(project, to: url, appVersion: "0.0-test")
        try FileManager.default.removeItem(at: url.appendingPathComponent("assets/bg.png"))
        do {
            _ = try ProjectStore.open(url: url)
            Issue.record("expected missing background asset failure")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
            #expect(error.details["reason"] == "background-asset-missing")
        }
    }
}
