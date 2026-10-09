import AppKit
import Foundation
import Testing

@testable import OCCore
@testable import OCPlatform

private func keyEvent(
    characters: String,
    ignoringModifiers: String? = nil,
    flags: NSEvent.ModifierFlags = [],
    keyCode: UInt16 = 0
) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: flags,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: ignoringModifiers ?? characters,
        isARepeat: false,
        keyCode: keyCode)
}

@Suite struct KeyLabelFormatterTests {
    @Test func commandChordUppercasesLetter() throws {
        let event = try #require(keyEvent(characters: "c", flags: .command, keyCode: 8))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "⌘C")
        #expect(formatted?.isShortcut == true)
    }

    @Test func plainTypingIsNotAShortcut() throws {
        let event = try #require(keyEvent(characters: "a", keyCode: 0))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "a")
        #expect(formatted?.isShortcut == false)
    }

    @Test func shiftAloneDoesNotMarkAShortcut() throws {
        let event = try #require(keyEvent(characters: "A", ignoringModifiers: "A", flags: .shift, keyCode: 0))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "A")
        #expect(formatted?.isShortcut == false)
    }

    @Test func controlOptionShiftChordOrdersSymbols() throws {
        let event = try #require(
            keyEvent(
                characters: "S", ignoringModifiers: "S",
                flags: [.control, .option, .shift, .command], keyCode: 1))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "⌃⌥⇧⌘S")
        #expect(formatted?.isShortcut == true)
    }

    @Test func specialGlyphsMap() {
        #expect(KeyLabelFormatter.specialGlyph(.leftArrow) == "←")
        #expect(KeyLabelFormatter.specialGlyph(.carriageReturn) == "⏎")
        #expect(KeyLabelFormatter.specialGlyph(.deleteForward) == "⌦")
        #expect(KeyLabelFormatter.specialGlyph(.tab) == "⇥")
    }

    @Test func escapeFormatsByKeyCode() throws {
        let event = try #require(keyEvent(characters: "\u{1B}", keyCode: KeyLabelFormatter.escapeKeyCode))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "⎋")
        #expect(formatted?.isShortcut == true)
    }

    @Test func backspaceIsAStructureShortcut() throws {
        // NSEvent reports the ⌫ key as `.delete`: a structure key
        // (like arrows), shown even in modifiers-only display.
        let bare = try #require(keyEvent(characters: "\u{7F}", keyCode: 51))
        #expect(bare.specialKey == .delete)
        #expect(KeyLabelFormatter.format(bare)?.label == "⌫")
        #expect(KeyLabelFormatter.format(bare)?.isShortcut == true)
        let chorded = try #require(keyEvent(characters: "\u{7F}", flags: .command, keyCode: 51))
        #expect(KeyLabelFormatter.format(chorded)?.label == "⌘⌫")
        #expect(KeyLabelFormatter.format(chorded)?.isShortcut == true)
    }

    @Test func functionKeyFormatsByKeyCode() throws {
        let event = try #require(keyEvent(characters: "\u{F705}", flags: .command, keyCode: 96))
        let formatted = KeyLabelFormatter.format(event)
        #expect(formatted?.label == "⌘F5")
        #expect(formatted?.isShortcut == true)
    }

    @Test func functionKeyLabelsMapCodes() {
        #expect(KeyLabelFormatter.functionKeyLabel(keyCode: 122) == "F1")
        #expect(KeyLabelFormatter.functionKeyLabel(keyCode: 96) == "F5")
        #expect(KeyLabelFormatter.functionKeyLabel(keyCode: 111) == "F12")
        #expect(KeyLabelFormatter.functionKeyLabel(keyCode: 0) == nil)
    }

    @Test func nonKeyEventsHaveNoLabel() throws {
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1))
        #expect(KeyLabelFormatter.format(event) == nil)
    }
}

@Suite struct GlobalInputObserverTests {
    @Test func flipConvertsAppKitOrigin() {
        let flipped = GlobalInputObserver.flipY(CGPoint(x: 100, y: 200), mainDisplayHeight: 1080)
        #expect(flipped.x == 100)
        #expect(flipped.y == 880)
    }

    @Test func startStopTransitionsRunning() async {
        let observer = GlobalInputObserver()
        await observer.start { _ in }
        #expect(await observer.isRunning == true)
        await observer.stop()
        #expect(await observer.isRunning == false)
        // Idempotent stops never trap.
        await observer.stop()
    }
}

@Suite struct DisplaySleepAssertionTests {
    @Test func acquireReleaseIsIdempotent() {
        let assertion = DisplaySleepAssertion()
        #expect(assertion.isHeld == false)
        assertion.acquire()
        assertion.acquire()
        #expect(assertion.isHeld == true)
        assertion.release()
        assertion.release()
        #expect(assertion.isHeld == false)
    }
}

@Suite struct FocusBridgeTests {
    private func tempStore() -> (FocusBridgeJournalStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FocusBridgeTests-\(UUID().uuidString)", isDirectory: true)
        return (
            FocusBridgeJournalStore(fileURL: root.appendingPathComponent("lease.json")),
            root
        )
    }

    @Test func unconfiguredBridgeReportsItself() {
        #expect(FocusBridge().isConfigured == false)
        #expect(FocusBridge(enterShortcutName: "  ").isConfigured == false)
        #expect(FocusBridge(enterShortcutName: "Record").isConfigured == true)
    }

    @Test func enterSuccessJournalsInvocation() async throws {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = FocusBridge(
            enterShortcutName: "Record", shortcutsExecutablePath: "/usr/bin/true", journal: store)
        try await bridge.enter()
        #expect(store.load()?.shortcutName == "Record")
    }

    @Test func enterFailureThrowsFocusError() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = FocusBridge(
            enterShortcutName: "Record", shortcutsExecutablePath: "/usr/bin/false", journal: store)
        do {
            try await bridge.enter()
            Issue.record("expected focusBridgeFailed")
        } catch let error as OCError {
            #expect(error.code == .focusBridgeFailed)
        } catch {
            Issue.record("wrong error type: \(error)")
        }
        #expect(store.load() == nil)
    }

    @Test func exitClearsJournalEvenWhenItFails() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try? store.save(FocusBridgeJournal(shortcutName: "Record"))
        let bridge = FocusBridge(
            enterShortcutName: "Record", exitShortcutName: "Off",
            shortcutsExecutablePath: "/usr/bin/false", journal: store)
        do {
            try await bridge.exit()
            Issue.record("expected focusBridgeFailed")
        } catch let error as OCError {
            #expect(error.code == .focusBridgeFailed)
        } catch {
            Issue.record("wrong error type: \(error)")
        }
        #expect(store.load() == nil)
    }

    @Test func reconcileWithoutJournalIsANoop() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        await FocusBridge.reconcile(
            store: store, exitShortcutName: "Off",
            shortcutsExecutablePath: "/usr/bin/false")
        #expect(store.load() == nil)
    }

    @Test func reconcileWithoutExitNameClears() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try? store.save(FocusBridgeJournal(shortcutName: "Record"))
        await FocusBridge.reconcile(
            store: store, exitShortcutName: "  ",
            shortcutsExecutablePath: "/usr/bin/false")
        #expect(store.load() == nil)
    }

    @Test func reconcileRunsExitAndClears() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try? store.save(FocusBridgeJournal(shortcutName: "Record"))
        await FocusBridge.reconcile(
            store: store, exitShortcutName: "Off",
            shortcutsExecutablePath: "/usr/bin/true")
        #expect(store.load() == nil)
    }

    @Test func reconcileClearsEvenWhenExitFails() async {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try? store.save(FocusBridgeJournal(shortcutName: "Record"))
        await FocusBridge.reconcile(
            store: store, exitShortcutName: "Off",
            shortcutsExecutablePath: "/usr/bin/false")
        #expect(store.load() == nil)
    }

    @Test func exitWithoutShortcutJustClears() async throws {
        let (store, root) = tempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try? store.save(FocusBridgeJournal(shortcutName: "Record"))
        let bridge = FocusBridge(enterShortcutName: "Record", journal: store)
        try await bridge.exit()
        #expect(store.load() == nil)
    }
}

@Suite struct RecordingEnvironmentClauseTests {
    @Test func displaySleepClauseAppliesAndReleases() async throws {
        let applier = LiveEnvironmentApplier()
        #expect(await applier.apply(.preventDisplaySleep) == .applied)
        #expect(applier.displaySleep.isHeld == true)
        try await applier.release(.preventDisplaySleep)
        #expect(applier.displaySleep.isHeld == false)
    }

    @Test func dimmingClauseSharesTheSleepHold() async {
        let applier = LiveEnvironmentApplier()
        let status = await applier.apply(.disableDimming)
        #expect(status == .degraded(reason: "shares-display-sleep-hold"))
        #expect(applier.displaySleep.isHeld == true)
        try? await applier.release(.disableDimming)
    }

    @Test func unconfiguredFocusBridgeIsUnsupported() async {
        let applier = LiveEnvironmentApplier()
        #expect(await applier.apply(.focusBridge) == .unsupported(reason: "no-shortcut-configured"))
    }

    @Test func configuredFocusBridgeAppliesAndReleases() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FocusClauseTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = FocusBridge(
            enterShortcutName: "Record",
            shortcutsExecutablePath: "/usr/bin/true",
            journal: FocusBridgeJournalStore(
                fileURL: root.appendingPathComponent("lease.json")))
        let applier = LiveEnvironmentApplier(focusBridge: bridge)
        #expect(await applier.apply(.focusBridge) == .applied)
        try await applier.release(.focusBridge)
        #expect(bridge.journal.load() == nil)
    }
}
