import Foundation
import OCCore
import OCSettings
import Testing

@Suite struct AnnotateSettingsTests {
    @Test func currentSchemaCarriesAnnotateDefaults() {
        let defaults = OCSettingsSnapshot.defaults
        #expect(defaults.schemaVersion == SettingsSchemaVersion.current)
        #expect(defaults.defaultTool == .select)
        #expect(!defaults.closeAfterExport)
        #expect(defaults.paletteColors == StoredColor.factoryPalette)
        #expect(defaults.paletteColors.count == 8)
        #expect(defaults.annotationPresets.isEmpty)
        #expect(defaults.highlighterBrushHeight == 28)
        #expect(defaults.highlighterSnapEnabled)
        #expect(defaults.counterStartNumber == 1)
        #expect(defaults.defaultArrowStyle == "straight")
        #expect(defaults.defaultTextStyle == "body")
        #expect(defaults.defaultCounterStyle == "filledCircle")
        #expect(defaults.recentProjects.isEmpty)
        #expect(defaults.backgroundPresets.isEmpty)
        #expect(defaults.defaultBackgroundDesignID == "linear-dusk")
    }

    @Test func v2BlobMigratesWithAnnotateDefaults() throws {
        // A stored v2 snapshot (no annotate keys) decodes with the new
        // keys defaulted and the version restamped.
        let json = """
            {"snapshot":{"schemaVersion":2,"launchAtLogin":true,"menuBarIconHidden":false,\
            "soundsEnabled":false,"hasCompletedOnboarding":true,"hotkeys":{}}}
            """
        let migrated = try SettingsMigration.migrate(Data(json.utf8))
        #expect(migrated.schemaVersion == SettingsSchemaVersion.current)
        #expect(migrated.launchAtLogin)
        #expect(migrated.defaultTool == .select)
        #expect(migrated.paletteColors == StoredColor.factoryPalette)
        #expect(migrated.backgroundPresets.isEmpty)
    }

    @Test func annotatePaneResetRestoresOnlyAnnotateKeys() async throws {
        let backend = InMemorySettingsBackend()
        let store = SettingsStore(backend: backend)
        await store.reload()
        try await store.update {
            $0.defaultTool = .arrow
            $0.paletteColors = []
            $0.defaultBackgroundDesignID = "solid-ink"
            $0.soundsEnabled = false
        }
        try await store.resetPane(.annotate)
        let snapshot = await store.current()
        #expect(snapshot.defaultTool == .select)
        #expect(snapshot.paletteColors == StoredColor.factoryPalette)
        // Neighboring panes are untouched by the scoped reset.
        #expect(snapshot.defaultBackgroundDesignID == "solid-ink")
        #expect(!snapshot.soundsEnabled)
    }

    @Test func backgroundPaneResetRestoresOnlyBackgroundKeys() async throws {
        let backend = InMemorySettingsBackend()
        let store = SettingsStore(backend: backend)
        await store.reload()
        try await store.update {
            $0.defaultBackgroundDesignID = "solid-ink"
            $0.defaultTool = .arrow
        }
        try await store.resetPane(.background)
        let snapshot = await store.current()
        #expect(snapshot.defaultBackgroundDesignID == "linear-dusk")
        #expect(snapshot.defaultTool == .arrow)
    }

    @Test func presetsPersistThroughEncodeRoundTrip() throws {
        var snapshot = OCSettingsSnapshot.defaults
        snapshot.annotationPresets = [
            PresetEnvelope(kind: "annotation-style.v1", name: "Brand arrow", payload: Data([1, 2, 3]))
        ]
        snapshot.backgroundPresets = [
            PresetEnvelope(kind: "background.v1", name: "Launch card", payload: Data([4, 5]))
        ]
        let restored = try SettingsMigration.migrate(SettingsMigration.encode(snapshot))
        #expect(restored.annotationPresets == snapshot.annotationPresets)
        #expect(restored.backgroundPresets == snapshot.backgroundPresets)
    }
}
