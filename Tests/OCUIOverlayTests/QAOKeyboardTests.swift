import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCExport
import TestSupport
import Testing

@testable import OCUIOverlay

@Suite(.serialized)
@MainActor
struct QAOKeyboardTests {
    private func imageItem(saved: Bool = false) throws -> QAOItem {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
        return QAOItem(
            kind: .area, thumbnail: NSImage(cgImage: image, size: NSSize(width: 64, height: 64)), fullImage: image,
            pixelSize: CGSize(width: 64, height: 64), byteCount: encoded.byteCount, filename: "Fixture.png",
            prepared: PreparedImage(encoded: encoded, filename: "Fixture.png"),
            savedURL: saved ? URL(fileURLWithPath: "/tmp/focused-fixture.png") : nil, autoSaved: saved, scale: .retina)
    }

    private func press(_ character: String, code: UInt16, flags: NSEvent.ModifierFlags, panel: QAOPanel) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: code))
        panel.keyDown(with: event)
    }

    @Test func commandCCopiesMovieBytesInsteadOfThePoster() throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard())
        let encoded = try ImageEncoder.encode(image, format: .png, quality: 1)
        let item = QAOItem(
            kind: .record, thumbnail: NSImage(cgImage: image, size: NSSize(width: 64, height: 64)),
            fullImage: image, pixelSize: CGSize(width: 64, height: 64), byteCount: 128,
            filename: "Fixture.mp4", prepared: PreparedImage(encoded: encoded, filename: "Fixture.mp4"),
            scale: .retina, movie: QAOMovie(durationSeconds: 1))
        let model = QAOModel()
        model.insert(item)
        var copiedFile = false
        model.onAction = { action, focused in
            if case .copyFile = action {
                copiedFile = focused?.id == item.id
            }
        }
        let panel = QAOPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.model = model
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c",
                isARepeat: false, keyCode: 8))
        panel.keyDown(with: event)
        #expect(copiedFile, "QAO-04/REC-15: movie Copy must never publish a poster image")
    }

    @Test func focusedImageSupportsPinOCRAndSavedTrashShortcuts() throws {
        let model = QAOModel()
        let item = try imageItem(saved: true)
        model.insert(item)
        let panel = QAOPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.model = model
        var actions: [QAOAction] = []
        model.onAction = { action, focused in
            #expect(focused?.id == item.id)
            actions.append(action)
        }
        try press("p", code: 35, flags: .command, panel: panel)
        try press("c", code: 8, flags: [.command, .shift], panel: panel)
        try press("\u{8}", code: 51, flags: .command, panel: panel)
        #expect(actions == [.pin, .ocr, .trash])
    }

    @Test func trashShortcutCannotDestroyAnUnsavedCapture() throws {
        let model = QAOModel()
        model.insert(try imageItem())
        let panel = QAOPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.model = model
        var actions: [QAOAction] = []
        model.onAction = { action, _ in actions.append(action) }
        try press("\u{8}", code: 51, flags: .command, panel: panel)
        #expect(actions.isEmpty)
        #expect(model.items.count == 1)
    }
}
