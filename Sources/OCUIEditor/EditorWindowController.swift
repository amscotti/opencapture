import AppKit
import Foundation
import OCAnnotation
import OCCore
import OCDesign
import SwiftUI

/// One editor window: hosts the root view, tracks title/dirty state,
/// confirms close on unsaved edits, floats on request, watches for
/// external file changes, and writes crash-recovery snapshots.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let model: EditorModel
    let window: EditorWindow
    /// Called when the window closes (after any confirmation).
    var onClose: (() -> Void)?
    /// Reloads the project from disk (external-change sheet).
    var onReloadRequested: (() -> Void)?

    private var trackingActive = false
    private var snapshotTask: Task<Void, Never>?
    private var snapshotGeneration: UInt64 = 0
    private var lastKnownModification: Date?
    private var lastKnownSize: UInt64?
    private let recoveryURL: URL?

    init(
        model: EditorModel,
        recoveryURL: URL? = nil,
        backgroundPresets: [BackgroundPresetRow] = [],
        onApplyBackgroundPreset: @escaping (BackgroundPresetRow) -> Void = { _ in },
        onCombine: @escaping () -> Void = {},
        onBackgroundCustomImage: @escaping () -> Void = {}
    ) {
        self.model = model
        self.recoveryURL = recoveryURL
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = model.documentName
        // The fixed tool strip and bottom bar clip below ~780pt; a
        // minimum keeps every control reachable.
        window.contentMinSize = NSSize(width: 800, height: 520)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: EditorRootView(
                model: model,
                backgroundPresets: backgroundPresets,
                onApplyBackgroundPreset: onApplyBackgroundPreset,
                onCombine: onCombine,
                onBackgroundCustomImage: onBackgroundCustomImage))
        self.window = window
        super.init()
        window.delegate = self
        window.editorModel = model
        window.onEscapeClose = { [weak self] in
            Task { @MainActor in self?.requestClose() }
        }
        model.undoManager = window.undoManager
        model.onAlwaysOnTopChange = { [weak window] floating in
            window?.level = floating ? .floating : .normal
        }
        model.exits.requestClose = { [weak self] in
            Task { @MainActor in self?.requestClose() }
        }
        recordFileFingerprint()
        track()
        syncChrome()
    }

    func show() {
        window.center()
        focus()
    }

    func focus() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func requestClose() {
        window.performClose(nil)
    }

    // MARK: - Chrome tracking

    private func track() {
        guard !trackingActive else {
            return
        }
        trackingActive = true
        withObservationTracking(
            {
                _ = model.document.revision
                _ = model.documentName
            },
            onChange: { [weak self] in
                Task { @MainActor in
                    guard let self else {
                        return
                    }
                    self.trackingActive = false
                    self.syncChrome()
                    self.scheduleSnapshot()
                    self.track()
                }
            })
    }

    private func syncChrome() {
        window.title = model.documentName
        window.isDocumentEdited = model.isDirty
    }

    // MARK: - Close confirmation

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        model.finishTextEditing()
        guard model.isDirty else {
            return true
        }
        let alert = NSAlert()
        alert.messageText = EditorStrings.unsavedTitle
        alert.informativeText = EditorStrings.unsavedMessage
        alert.addButton(withTitle: EditorStrings.unsavedSave)
        alert.addButton(withTitle: EditorStrings.unsavedDiscard)
        alert.addButton(withTitle: EditorStrings.unsavedCancel)
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if let saveAndClose = model.exits.onSaveProjectAndClose {
                saveAndClose()
                return false
            }
            model.exits.onSaveProject()
            // If the save cleared the dirty flag, close may proceed.
            return !model.isDirty
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        deleteSnapshot()
        onClose?()
    }

    // MARK: - External changes

    func windowDidBecomeMain(_ notification: Notification) {
        checkExternalChange()
    }

    private func recordFileFingerprint() {
        guard let url = model.project.sourceURL else {
            lastKnownModification = nil
            lastKnownSize = nil
            return
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        lastKnownModification = attributes?[.modificationDate] as? Date
        lastKnownSize = attributes?[.size] as? UInt64
    }

    /// Compares the source file against its fingerprint. A changed file
    /// with unsaved edits offers reload-or-keep; a changed file with no
    /// edits reloads silently with a toast.
    func checkExternalChange() {
        guard let url = model.project.sourceURL else {
            return
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modification = attributes?[.modificationDate] as? Date
        let size = attributes?[.size] as? UInt64
        guard modification != lastKnownModification || size != lastKnownSize else {
            return
        }
        recordFileFingerprint()
        if !model.isDirty {
            onReloadRequested?()
            return
        }
        let alert = NSAlert()
        alert.messageText = EditorStrings.externalChangeTitle
        alert.informativeText = EditorStrings.externalChangeMessage
        alert.addButton(withTitle: EditorStrings.externalChangeReload)
        alert.addButton(withTitle: EditorStrings.externalChangeKeep)
        if alert.runModal() == .alertFirstButtonReturn {
            onReloadRequested?()
        }
    }

    func noteSaved() {
        recordFileFingerprint()
        syncChrome()
        deleteSnapshot()
    }

    // MARK: - Recovery snapshots

    private func scheduleSnapshot() {
        guard recoveryURL != nil, model.isDirty else {
            return
        }
        snapshotTask?.cancel()
        snapshotGeneration &+= 1
        let generation = snapshotGeneration
        snapshotTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.snapshotGeneration == generation else {
                return
            }
            await self.writeSnapshot(generation: generation)
        }
    }

    private func writeSnapshot(generation: UInt64) async {
        guard let recoveryURL, model.isDirty, snapshotGeneration == generation else {
            return
        }
        let project = model.project
        let version = SnapshotVersion.current
        await RecoverySnapshotStore.shared.save(
            project: project, to: recoveryURL, appVersion: version, generation: generation)
    }

    private func deleteSnapshot() {
        snapshotGeneration &+= 1
        let generation = snapshotGeneration
        snapshotTask?.cancel()
        snapshotTask = nil
        guard let recoveryURL else {
            return
        }
        try? FileManager.default.removeItem(at: recoveryURL)
        Task {
            await RecoverySnapshotStore.shared.invalidate(url: recoveryURL, through: generation)
        }
    }
}

/// Serializes off-MainActor recovery writes and cancellations so encoding/IO
/// never blocks typing/drags and a late write never resurrects a deleted file.
private actor RecoverySnapshotStore {
    static let shared = RecoverySnapshotStore()
    private var invalidatedGeneration: [String: UInt64] = [:]

    func save(project: LoadedProject, to url: URL, appVersion: String, generation: UInt64) {
        let key = url.standardizedFileURL.path
        if let invalidated = invalidatedGeneration[key], generation <= invalidated {
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try? ProjectStore.save(project, to: url, appVersion: appVersion)
        if let invalidated = invalidatedGeneration[key], generation <= invalidated {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func invalidate(url: URL, through generation: UInt64) {
        let key = url.standardizedFileURL.path
        invalidatedGeneration[key] = max(invalidatedGeneration[key] ?? 0, generation)
        try? FileManager.default.removeItem(at: url)
    }
}

/// Version stamp for recovery snapshots. The app bundle version is
/// preferred; this fallback keeps the controller testable standalone.
enum SnapshotVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
    }
}
