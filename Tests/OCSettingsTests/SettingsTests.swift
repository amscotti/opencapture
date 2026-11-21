import Foundation
import OCSettings
import Testing

@Suite struct SettingsSchemaTests {
    @Test func defaultsAreFirstLaunchState() {
        let defaults = OCSettingsSnapshot.defaults
        #expect(defaults.schemaVersion == SettingsSchemaVersion.current)
        #expect(defaults.launchAtLogin == false)
        #expect(defaults.menuBarIconHidden == false)
        #expect(defaults.soundsEnabled == true)
        #expect(defaults.hasCompletedOnboarding == false)
        #expect(defaults.hotkeys.isEmpty)
    }

    @Test func migrationTreatsMissingDataAsFirstLaunch() throws {
        #expect(try SettingsMigration.migrate(nil) == OCSettingsSnapshot.defaults)
    }

    @Test func migrationRoundTripsCurrentSchema() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.launchAtLogin = true
        snapshot.hotkeys = ["app.showSettings": StoredHotkey(keyCode: 1, modifiers: 0x100)]
        let restored = try SettingsMigration.migrate(try SettingsMigration.encode(snapshot))
        #expect(restored == snapshot)
    }

    @Test func migrationRefusesNewerSchema() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.schemaVersion = SettingsSchemaVersion.current + 1
        // The on-disk shape wraps the snapshot; encode through that shape.
        let wrapped = try JSONEncoder().encode(["snapshot": snapshot])
        #expect(throws: SettingsError.newerSchema(version: SettingsSchemaVersion.current + 1)) {
            try SettingsMigration.migrate(wrapped)
        }
    }

    @Test func migrationRefusesCorruptData() {
        #expect(throws: SettingsError.self) {
            try SettingsMigration.migrate(Data("not-json".utf8))
        }
    }

    @Test func perPaneResetRestoresOnlyItsKeys() {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.launchAtLogin = true
        snapshot.menuBarIconHidden = true
        snapshot.soundsEnabled = false
        snapshot.hotkeys = ["app.showSettings": StoredHotkey(keyCode: 1, modifiers: 0x100)]
        let generalReset = SettingsPane.general.reset(in: snapshot)
        #expect(generalReset.launchAtLogin == false)
        #expect(generalReset.menuBarIconHidden == false)
        #expect(generalReset.soundsEnabled == true)
        #expect(generalReset.hotkeys.count == 1)
        let shortcutsReset = SettingsPane.shortcuts.reset(in: snapshot)
        #expect(shortcutsReset.hotkeys.isEmpty)
        #expect(shortcutsReset.launchAtLogin == true)
        #expect(SettingsPane.about.reset(in: snapshot) == snapshot)
    }

    @Test func everyPaneIsListed() {
        #expect(
            Set(SettingsPane.allCases)
                == [
                    .general, .screenshots, .recording, .annotate, .background, .quickAccess, .shortcuts,
                    .history, .advanced, .about,
                ])
    }
}

@Suite struct SettingsStoreTests {
    @Test func updatePersistsAndNotifies() async throws {
        let backend = InMemorySettingsBackend()
        let store = SettingsStore(backend: backend)
        #expect(await store.current() == OCSettingsSnapshot.defaults)
        var iterator = await store.changes().makeAsyncIterator()
        // The stream replays the current snapshot first.
        #expect(await iterator.next() == OCSettingsSnapshot.defaults)
        try await store.update { $0.soundsEnabled = false }
        #expect(await store.current().soundsEnabled == false)
        #expect(await iterator.next()?.soundsEnabled == false)
        // A fresh store over the same backend sees the persisted value.
        let reopened = SettingsStore(backend: backend)
        #expect(await reopened.current() == OCSettingsSnapshot.defaults)
        await reopened.reload()
        #expect(await reopened.current().soundsEnabled == false)
        #expect(await reopened.loadError == nil)
    }

    @Test func failedPersistenceLeavesStateUntouched() async throws {
        let backend = FailingBackend()
        let store = SettingsStore(backend: backend)
        var didThrow = false
        do {
            try await store.update { $0.soundsEnabled = false }
        } catch is SettingsError {
            didThrow = true
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(didThrow)
        #expect(await store.current().soundsEnabled == true)
    }

    @Test func corruptDataFallsBackToDefaultsWithError() async throws {
        let backend = InMemorySettingsBackend(data: Data("not-json".utf8))
        let store = SettingsStore(backend: backend)
        await store.reload()
        #expect(await store.current() == OCSettingsSnapshot.defaults)
        let error = await store.loadError
        #expect(error != nil)
        // Stored bytes are untouched by the failed load.
        #expect(await backend.load() == Data("not-json".utf8))
    }

    @Test func resetPaneGoesThroughUpdatePath() async throws {
        let backend = InMemorySettingsBackend()
        let store = SettingsStore(backend: backend)
        try await store.update {
            $0.soundsEnabled = false
            $0.hotkeys = ["app.showSettings": StoredHotkey(keyCode: 1, modifiers: 0x100)]
        }
        try await store.resetPane(.general)
        let snapshot = await store.current()
        #expect(snapshot.soundsEnabled == true)
        #expect(snapshot.hotkeys.count == 1)
    }

    @Test func storedHotkeyIsCodable() throws {
        let hotkey = StoredHotkey(keyCode: 122, modifiers: 0x1100)
        let decoded = try JSONDecoder().decode(StoredHotkey.self, from: JSONEncoder().encode(hotkey))
        #expect(decoded == hotkey)
    }

    @Test func userDefaultsBackendPersistsAcrossStoreInstances() async throws {
        let suite = "opencapture.test.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let writer = SettingsStore(backend: UserDefaultsSettingsBackend(defaults: defaults, key: "prefs.v1"))
        await writer.reload()
        try await writer.update {
            $0.soundsEnabled = false
            $0.urlsEnabled = true
            $0.hotkeys = ["app.showSettings": StoredHotkey(keyCode: 44, modifiers: 0x300)]
        }

        let reader = SettingsStore(backend: UserDefaultsSettingsBackend(defaults: defaults, key: "prefs.v1"))
        await reader.reload()
        let loaded = await reader.current()
        #expect(loaded.soundsEnabled == false)
        #expect(loaded.urlsEnabled == true)
        #expect(loaded.hotkeys["app.showSettings"] == StoredHotkey(keyCode: 44, modifiers: 0x300))
        #expect(await reader.loadError == nil)
    }
}

private actor FailingBackend: SettingsBackend {
    func load() async -> Data? {
        nil
    }

    func save(_ data: Data) async throws {
        throw SettingsError.backendFailure(details: "injected")
    }
}
