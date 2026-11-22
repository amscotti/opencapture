import Foundation
import OCCore
import OCSettings
import TestSupport
import Testing

private func makePinStore() throws -> (PinStore, URL) {
    let root = try makeTemporaryTestDirectory(prefix: "OCPinStoreTest")
    let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
    let store = PinStore(root: root.appendingPathComponent("Pins", isDirectory: true), files: files)
    return (store, root)
}

private let sampleFrame = StoredRect(minX: 100, minY: 200, width: 320, height: 240)

@Suite struct PinStoreTests {
    @Test func addPersistsStateAndIndependentAsset() async throws {
        let (store, root) = try makePinStore()
        defer { removeTemporaryTestDirectory(root) }
        let record = try await store.add(
            displayName: "ref", pngData: Data("pin-bytes".utf8),
            pixelWidth: 64, pixelHeight: 48, frame: sampleFrame)
        #expect(record.opacity == 1)
        #expect(record.locked == false)
        #expect(try await store.assetData(id: record.id) == Data("pin-bytes".utf8))
        // A fresh store restores state and assets across restart.
        let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let reopened = PinStore(root: root.appendingPathComponent("Pins", isDirectory: true), files: files)
        let restored = try #require(await reopened.pin(id: record.id))
        #expect(restored == record)
        #expect(try await reopened.assetData(id: record.id) == Data("pin-bytes".utf8))
    }

    @Test func updateClampsOpacityAndKeepsLock() async throws {
        let (store, root) = try makePinStore()
        defer { removeTemporaryTestDirectory(root) }
        var record = try await store.add(
            displayName: "ref", pngData: Data("pin-bytes".utf8),
            pixelWidth: 64, pixelHeight: 48, frame: sampleFrame)
        record.opacity = 5
        record.locked = true
        record.hidden = true
        try await store.update(record)
        let reloaded = try #require(await store.pin(id: record.id))
        #expect(reloaded.opacity == 1)
        #expect(reloaded.locked == true)
        #expect(reloaded.hidden == true)
        record.opacity = 0
        try await store.update(record)
        #expect(await store.pin(id: record.id)?.opacity == PinStore.minOpacity)
        // Asset bytes are immutable under view edits.
        #expect(try await store.assetData(id: record.id) == Data("pin-bytes".utf8))
    }

    @Test func removeDeletesStateAndAssetOnly() async throws {
        let (store, root) = try makePinStore()
        defer { removeTemporaryTestDirectory(root) }
        let first = try await store.add(
            displayName: "a", pngData: Data("a".utf8),
            pixelWidth: 8, pixelHeight: 8, frame: sampleFrame)
        let second = try await store.add(
            displayName: "b", pngData: Data("b".utf8),
            pixelWidth: 8, pixelHeight: 8, frame: sampleFrame)
        try await store.remove(id: first.id)
        #expect(await store.pin(id: first.id) == nil)
        #expect(await store.pin(id: second.id) != nil)
        #expect(try await store.assetData(id: second.id) == Data("b".utf8))
    }

    @Test func corruptStateLoadsEmptyWithoutOverwrite() async throws {
        let (store, root) = try makePinStore()
        defer { removeTemporaryTestDirectory(root) }
        let pinsRoot = root.appendingPathComponent("Pins", isDirectory: true)
        try FileManager.default.createDirectory(at: pinsRoot, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: pinsRoot.appendingPathComponent("state.json"))
        #expect(await store.allPins().isEmpty)
        #expect(try Data(contentsOf: pinsRoot.appendingPathComponent("state.json")) == Data("not-json".utf8))
    }

    @Test func missingAssetDropsItsRecord() async throws {
        let (store, root) = try makePinStore()
        defer { removeTemporaryTestDirectory(root) }
        let record = try await store.add(
            displayName: "ref", pngData: Data("pin-bytes".utf8),
            pixelWidth: 64, pixelHeight: 48, frame: sampleFrame)
        let pinsRoot = root.appendingPathComponent("Pins", isDirectory: true)
        try FileManager.default.removeItem(
            at: pinsRoot.appendingPathComponent("assets/\(record.assetFilename)"))
        let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let reopened = PinStore(root: pinsRoot, files: files)
        #expect(await reopened.allPins().isEmpty)
    }
}

@Suite struct AfterCaptureFullRulesTests {
    @Test func planMapsImageFlagsOnly() {
        let rules = AfterCaptureRules(
            autoSave: true, autoCopyImage: true, autoPin: true, openInEditor: true,
            recording: ReservedRecordingRules(autoSave: true, autoCopy: true))
        let plan = OutputPlan.plan(rules: rules)
        #expect(plan.save && plan.copyImage && plan.pin && plan.openEditor)
        // Recording flags never leak into the image plan: disabling image
        // rules stays disabled even when recording rules are enabled.
        let reserved = AfterCaptureRules(
            autoSave: false, autoCopyImage: false,
            recording: ReservedRecordingRules(autoSave: true, autoCopy: true))
        #expect(OutputPlan.plan(rules: reserved).save == false)
        #expect(OutputPlan.plan(rules: reserved).copyImage == false)
    }

    @Test func recordingFlagsExecuteAndPersist() throws {
        let rules = AfterCaptureRules(recording: ReservedRecordingRules(autoSave: true))
        #expect(rules.issues().isEmpty)
        let plan = RecordingOutputPlan.plan(rules: rules)
        #expect(plan.save == true)
        #expect(plan.copyFile == false)
        let data = try JSONEncoder().encode(rules)
        let restored = try JSONDecoder().decode(AfterCaptureRules.self, from: data)
        #expect(restored.recording.autoSave == true)
        #expect(restored.issues().isEmpty)
        #expect(AfterCaptureRules().issues().isEmpty)
        let idle = RecordingOutputPlan.plan(rules: AfterCaptureRules())
        #expect(idle.save == false)
        #expect(idle.copyFile == false)
    }

    @Test func legacyPayloadsDecodeWithNewDefaults() throws {
        let data = Data(#"{"autoSave":false}"#.utf8)
        let rules = try JSONDecoder().decode(AfterCaptureRules.self, from: data)
        #expect(rules.autoSave == false)
        #expect(rules.autoCopyImage == false)
        #expect(rules.autoPin == false)
        #expect(rules.openInEditor == false)
    }
}

@Suite struct WorkflowSettingsTests {
    @Test func newKeysDefaultAndResetPerPane() async throws {
        let backend = InMemorySettingsBackend()
        let store = SettingsStore(backend: backend)
        await store.reload()
        let defaults = await store.current()
        #expect(defaults.historyRetention == .oneWeek)
        #expect(defaults.pinAppearance == PinAppearancePrefs())
        #expect(defaults.urlsEnabled == true)
        try await store.update {
            $0.historyRetention = .off
            $0.pinAppearance.showsShadow = false
            $0.urlsEnabled = false
        }
        try await store.resetPane(.history)
        var snapshot = await store.current()
        #expect(snapshot.historyRetention == .oneWeek)
        // Other panes are untouched by a scoped reset.
        #expect(snapshot.urlsEnabled == false)
        try await store.resetPane(.quickAccess)
        snapshot = await store.current()
        #expect(snapshot.pinAppearance == PinAppearancePrefs())
        try await store.resetPane(.advanced)
        #expect(await store.current().urlsEnabled == true)
    }

    @Test func olderSchemaLoadsWithWorkflowDefaults() throws {
        let data = Data(#"{"snapshot":{"schemaVersion":4,"launchAtLogin":true}}"#.utf8)
        let migrated = try SettingsMigration.migrate(data)
        #expect(migrated.schemaVersion == SettingsSchemaVersion.current)
        #expect(migrated.launchAtLogin == true)
        #expect(migrated.historyRetention == .oneWeek)
        #expect(migrated.pinAppearance == PinAppearancePrefs())
        #expect(migrated.urlsEnabled == true)
    }
}
