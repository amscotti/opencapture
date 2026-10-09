import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCSettings
import TestSupport
import Testing

@testable import OCUIEditor

/// Style presets save, list, and apply; foreign envelopes never break
/// the inspector picker.
@Suite struct StylePresetApplyTests {
    @MainActor
    private static func model(presets: [PresetEnvelope] = []) throws -> EditorModel {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 120, height: 80))
        let document = AnnotationDocument(baseImage: base)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:])
        let project = LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
        var settings = OCSettingsSnapshot.defaults
        settings.annotationPresets = presets
        return EditorModel(
            project: project, documentName: "Test",
            settings: settings,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
    }

    private static func presetEnvelope(named name: String) throws -> PresetEnvelope {
        let preset = AnnotationStylePreset(
            tool: EditorToolID.arrow.rawValue,
            color: AnnotationColor(red: 1, green: 0, blue: 0),
            lineWidth: 9, fontSize: 24, arrowStyle: .curved)
        return try AnnotationStylePresets.envelope(name: name, preset: preset)
    }

    @Test @MainActor func savedPresetDecodesIntoPickerRows() throws {
        let model = try Self.model(presets: [Self.presetEnvelope(named: "Callout")])
        #expect(model.stylePresetRows.count == 1)
        #expect(model.stylePresetRows[0].name == "Callout")
        #expect(model.stylePresetRows[0].preset.lineWidth == 9)
    }

    @Test @MainActor func foreignEnvelopesSkipped() throws {
        let foreign = PresetEnvelope(kind: "studio-clip.v1", name: "X", payload: Data())
        let model = try Self.model(presets: [foreign])
        #expect(model.stylePresetRows.isEmpty)
    }

    @Test @MainActor func saveAppendsLiveRow() throws {
        let model = try Self.model()
        model.tool = .arrow
        model.saveStylePreset(name: "Fresh")
        #expect(model.stylePresetRows.count == 1)
        #expect(model.stylePresetRows[0].name == "Fresh")
    }

    @Test @MainActor func applySwitchesToolAndRestylesSelection() throws {
        let model = try Self.model(presets: [Self.presetEnvelope(named: "Callout")])
        model.tool = .select
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let id = try #require(model.document.objects.first?.id)
        model.select(id: id, additive: false)
        model.applyStylePreset(model.stylePresetRows[0])
        #expect(model.tool == .arrow)
        #expect(model.arrowStyle == .curved)
        #expect(model.lineWidth == 9)
        let updated = try #require(model.document.object(id: id))
        guard case .shape(_, let shape) = updated else {
            Issue.record("expected a shape after restyle")
            return
        }
        #expect(shape.lineWidth == 9)
    }
}

/// File-menu Save/Export reach the key editor window through the
/// responder chain. The App target references these selectors through
/// a private protocol; this suite pins the names on the window side.
@Suite struct EditorWindowActionTests {
    @Test @MainActor func windowRespondsToFileMenuActions() {
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        #expect(window.responds(to: NSSelectorFromString("saveEditorProject:")))
        #expect(window.responds(to: NSSelectorFromString("saveProjectDocument:")))
        #expect(window.responds(to: NSSelectorFromString("exportEditorImage:")))
        #expect(window.responds(to: NSSelectorFromString("pinEditorImage:")))
        #expect(window.responds(to: NSSelectorFromString("printEditorImage:")))
    }

    /// MainActor-confined call recorder for @Sendable exit closures.
    private final class CallRecorder: @unchecked Sendable {
        var saveCount = 0
        var exportCount = 0
    }

    @Test @MainActor func saveActionFiresSaveExit() throws {
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 32, height: 32))
        let document = AnnotationDocument(baseImage: base)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:])
        let project = LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
        let model = EditorModel(
            project: project, documentName: "Test",
            settings: OCSettingsSnapshot.defaults,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
        let calls = CallRecorder()
        model.exits.onSaveProject = { calls.saveCount += 1 }
        model.exits.onExportImage = { calls.exportCount += 1 }
        window.editorModel = model
        window.saveEditorProject(nil)
        window.exportEditorImage(nil)
        #expect(calls.saveCount == 1)
        #expect(calls.exportCount == 1)
    }
}
