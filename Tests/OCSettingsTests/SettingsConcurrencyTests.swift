import Foundation
import OCSettings
import Testing

private actor YieldingSettingsBackend: SettingsBackend {
    private var bytes: Data?

    func load() async -> Data? {
        bytes
    }

    func save(_ data: Data) async throws {
        try await Task.sleep(for: .milliseconds(3))
        bytes = data
    }
}

private enum InjectedSettingsFailure: Error { case save }

private actor FailFirstSettingsBackend: SettingsBackend {
    private var bytes: Data?
    private var writes = 0
    private var firstStarted: CheckedContinuation<Void, Never>?

    func load() async -> Data? { bytes }

    func waitForFirstWrite() async {
        if writes > 0 { return }
        await withCheckedContinuation { firstStarted = $0 }
    }

    func save(_ data: Data) async throws {
        writes += 1
        let number = writes
        firstStarted?.resume()
        firstStarted = nil
        try await Task.sleep(for: .milliseconds(3))
        if number == 1 { throw InjectedSettingsFailure.save }
        bytes = data
    }
}

@Suite struct SettingsConcurrencyTests {
    @Test func failedCommitReleasesTheNextQueuedMutationAndKeepsRollback() async throws {
        let backend = FailFirstSettingsBackend()
        let settings = SettingsStore(backend: backend)
        let failed = Task {
            do {
                try await settings.update { $0.soundsEnabled = false }
                return false
            } catch { return true }
        }
        await backend.waitForFirstWrite()
        try await settings.update { $0.menuBarIconHidden = true }
        #expect(await failed.value)
        let current = await settings.current()
        #expect(current.soundsEnabled, "WF-04: failed persistence cannot publish the abandoned mutation")
        #expect(current.menuBarIconHidden, "WF-04: a failed writer cannot wedge the next mutation")
        let stored = try SettingsMigration.migrate(await backend.load())
        #expect(stored == current)
    }

    @Test func counterAllocationReturnsDistinctValuesAcrossSuspendingCommits() async throws {
        let settings = SettingsStore(backend: YieldingSettingsBackend())
        let initial = await settings.current().counterNext
        let allocated = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    try await settings.update {
                        let value = $0.counterNext
                        $0.counterNext += 1
                        return value
                    }
                }
            }
            var values: [Int] = []
            for try await value in group { values.append(value) }
            return values
        }
        #expect(
            Set(allocated) == Set(initial..<(initial + 20)), "WF-06: allocation and persistence form one transaction")
    }

    @Test func concurrentMutationsDoNotOverwriteOneAnother() async throws {
        let backend = YieldingSettingsBackend()
        let settings = SettingsStore(backend: backend)
        let initial = await settings.current().counterNext
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    try await settings.update { $0.counterNext += 1 }
                }
            }
            try await group.waitForAll()
        }
        #expect(await settings.current().counterNext == initial + 20, "WF-04/06: commits must serialize across awaits")
        let stored = try SettingsMigration.migrate(await backend.load())
        #expect(stored.counterNext == initial + 20)
    }
}
