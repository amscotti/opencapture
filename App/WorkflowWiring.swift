import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCUIEditor
import OCUIHistory
import OCUIOverlay
import OCUISettings

/// History, pin, Services, and pane wiring for the composition root.
/// Lives outside the delegate so both files stay under the body-length
/// rule. All entry points are MainActor: windows, panels, and the
/// pin fleet are main-thread objects.
extension AppDelegate {
    func annotateCapture(_ item: QAOItem) {
        do {
            editorDocuments.openImage(try item.resolvedImage(), name: item.filename, sourceID: item.id)
        } catch {
            AlertPresenter.show((error as? OCError) ?? OCError(code: .outputFailed))
        }
    }

    /// Creates the history browser, pin fleet, and Services provider,
    /// and injects every cross-module callback. Called once from
    /// `setupServices` on the main actor.
    @MainActor
    func wireWorkflow() async {
        let manager = PinManager(store: pinStore)
        pinManager = manager
        wireSession(manager: manager)
        wireHistoryBrowser()
        wireServices()
        await activateWorkflow(manager: manager)
    }

    @MainActor
    private func wireSession(manager: PinManager) {
        session.historyStore = historyStore
        session.pinManager = manager
        session.onAnnotateHistoryImage = { [weak self] image, name in
            self?.editorDocuments.openImage(image, name: name)
        }
        session.onOpenHistoryProject = { [weak self] url in
            Task { [weak self] in await self?.editorDocuments.open(urls: [url]) }
        }
        session.onRecordingElapsed = { [weak self] elapsed in
            self?.menus?.setRecordingElapsed(elapsed)
        }
        editorDocuments.onImport = { [weak self] record in
            Task { [weak self] in
                guard let self else {
                    return
                }
                await self.session.recordImport(record, snapshot: await self.settingsStore.current())
            }
        }
        editorDocuments.onPinImage = { [weak self] image, name in
            Task { [weak self] in await self?.session.pinImage(image, name: name) }
        }
        editorDocuments.onMovieURL = { [weak self] url in
            Task { @MainActor [weak self] in self?.session.importMovie(url: url) }
        }
        manager.onAction = { [weak self] id, action in
            Task { [weak self] in await self?.session.pinAction(id: id, action: action) }
        }
        viewModel.workflowActions = makeWorkflowPaneActions()
        menus?.overlaysHiddenProvider = { [weak self] in
            self?.session.qaoModel.overlaysHidden ?? false
        }
        menus?.onPinFiles = { [weak self] urls in
            Task { [weak self] in
                for url in urls {
                    await self?.session.pinFile(url)
                }
            }
        }
    }

    @MainActor
    private func wireHistoryBrowser() {
        historyModel = HistoryBrowserModel(actions: makeHistoryActions())
        if let historyModel {
            historyWindowController = HistoryWindowController(model: historyModel)
        }
    }

    @MainActor
    func wireServices() {
        serviceProvider.onAnnotateURLs = { [weak self] urls in
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                await self?.editorDocuments.open(urls: urls)
            }
        }
        serviceProvider.onPinURLs = { [weak self] urls in
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                for url in urls {
                    await self?.session.pinFile(url)
                }
            }
        }
        serviceProvider.onAnnotateTIFF = { [weak self] data in
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                self?.openTIFF(data, pin: false)
            }
        }
        serviceProvider.onPinTIFF = { [weak self] data in
            Task { @MainActor [weak self] in
                await self?.awaitSetup()
                self?.openTIFF(data, pin: true)
            }
        }
        NSApplication.shared.servicesProvider = serviceProvider
    }

    /// Applies the persisted snapshot: pin appearance, history
    /// retention + prune, and pin restore into the visible displays.
    @MainActor
    private func activateWorkflow(manager: PinManager) async {
        let snapshot = await settingsStore.current()
        refreshPinAppearance(snapshot)
        await historyStore.setRetention(snapshot.historyRetention)
        _ = await historyStore.prune()
        await manager.restoreAll(
            visibleFrames: NSScreen.screens.map { $0.visibleFrame })
    }

    /// Opens the history browser, syncing its retention and storage
    /// footer first.
    @MainActor
    func showHistory() {
        Task {
            let snapshot = await settingsStore.current()
            await historyStore.setRetention(snapshot.historyRetention)
            let report = await historyStore.storageReport()
            historyModel?.retention = snapshot.historyRetention
            historyModel?.storage = report
            historyWindowController?.show()
        }
    }

    /// Pins one history entry's image (projects cannot pin: only
    /// flattened images float).
    @MainActor
    func pinHistoryEntry(_ entry: HistoryEntry) async {
        guard entry.kind.isAvailable, entry.kind != .project, entry.kind != .studio else {
            AlertPresenter.show(OCError(code: .historyKindUnavailable))
            return
        }
        guard let data = try? await historyStore.originalData(id: entry.id),
            let image = SessionController.decodeImage(data)
        else {
            AlertPresenter.show(OCError(code: .pinAssetMissing))
            return
        }
        await session.pinImage(image, name: entry.displayName)
    }

    @MainActor
    func refreshPinAppearance(_ snapshot: OCSettingsSnapshot) {
        pinManager?.refreshAppearance(
            PinAppearanceView(
                showsBorder: snapshot.pinAppearance.showsBorder,
                showsShadow: snapshot.pinAppearance.showsShadow,
                cornerRadius: snapshot.pinAppearance.cornerRadius))
    }

    @MainActor
    private func openTIFF(_ data: Data, pin: Bool) {
        guard let image = SessionController.decodeImage(data) else {
            AlertPresenter.show(OCError(code: .annotationInvalid, details: ["reason": "tiff-undecodable"]))
            return
        }
        if pin {
            Task {
                await session.pinImage(image, name: "service-image")
            }
        } else {
            editorDocuments.openImage(image, name: "service-image")
        }
    }

    // MARK: - Action tables

    @MainActor
    private func makeHistoryActions() -> HistoryBrowserActions {
        HistoryBrowserActions(
            reload: { [historyStore] in
                await historyStore.entries(pageSize: Int.max)
            },
            loadThumbnail: { [historyStore] id in
                guard let data = try? await historyStore.thumbnailData(id: id) else {
                    return nil
                }
                return NSImage(data: data)
            },
            annotate: { [weak self] entry in
                Task { [weak self] in await self?.session.historyAnnotate(entry: entry) }
            },
            pin: { [weak self] entry in
                Task { [weak self] in await self?.pinHistoryEntry(entry) }
            },
            copy: { [weak self] entry in
                Task { [weak self] in await self?.session.historyCopy(entry: entry) }
            },
            reveal: { [weak self] entry in
                Task { @MainActor [weak self] in self?.session.historyReveal(entry: entry) }
            },
            restore: { [weak self] entry in
                Task { [weak self] in await self?.session.historyRestore(entry: entry) }
            },
            ocr: { [weak self] entry in
                Task { [weak self] in await self?.session.historyOCR(entry: entry) }
            },
            rename: { [weak self] entry, name in
                await self?.session.historyRename(entry: entry, name: name)
            },
            deleteEntries: { [weak self] entries in
                await self?.session.historyDelete(entries: entries)
            },
            clear: { [weak self] in
                await self?.session.historyClear()
            },
            openMovie: { [weak self] entry in
                Task { [weak self] in await self?.session.historyOpenMovie(entry: entry) }
            })
    }

    @MainActor
    private func makeWorkflowPaneActions() -> WorkflowPaneActions {
        WorkflowPaneActions(
            loadHistoryStats: { [historyStore] in
                let report = await historyStore.storageReport()
                return HistoryPaneStats(itemCount: report.itemCount, totalBytes: report.totalBytes)
            },
            openHistory: { [weak self] in
                Task { @MainActor [weak self] in self?.showHistory() }
            },
            clearHistory: { [historyStore] in
                _ = await historyStore.clear()
            },
            clearManagedData: { [historyStore, filesStore, weak self] in
                // Clears history entries, pins, staged temp files, and
                // logs. Saved projects and user exports are never
                // touched. Returns per-store counts for the toast.
                let historyRemoved = await historyStore.clear()
                let pinsRemoved = await self?.clearPins() ?? 0
                let tempRemoved = await filesStore.reconcileAbandonedStages()
                let recordingActive = await MainActor.run { self?.session.recordingRun != nil }
                let recordingTempRemoved = RecordingReconciler.clearInactiveStaging(
                    stagingRoot: OCPaths.default().recordingsTemp, isRecordingActive: recordingActive)
                let logsRemoved = AppDelegate.clearLogs()
                return ClearManagedDataReport(
                    historyRemoved: historyRemoved, pinsRemoved: pinsRemoved,
                    tempRemoved: tempRemoved + recordingTempRemoved, logsRemoved: logsRemoved)
            })
    }

    /// Closes every pin, returning the removed count for the
    /// clear-managed-data report.
    @MainActor
    private func clearPins() async -> Int {
        let count = pinManager?.pinCount ?? 0
        await pinManager?.closeAll()
        return count
    }

    nonisolated private static func clearLogs() -> Int {
        let logs = OCPaths.default().logs
        let contents =
            (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for url in contents where (try? FileManager.default.removeItem(at: url)) != nil {
            removed += 1
        }
        return removed
    }
}
