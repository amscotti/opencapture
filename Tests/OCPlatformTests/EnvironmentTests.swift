import CoreGraphics
import Foundation
import OCCore
import OCPlatform
import Testing

private struct FakeApplier: EnvironmentApplier {
    var applyStatus: ClauseStatus = .applied
    var releaseFailure: (clause: EnvironmentClause, message: String)?
    let events: LockedEvents

    func apply(_ clause: EnvironmentClause) async -> ClauseStatus {
        events.append("apply:\(clause.rawValue)")
        return applyStatus
    }

    func release(_ clause: EnvironmentClause) async throws {
        events.append("release:\(clause.rawValue)")
        if let failure = releaseFailure, failure.clause == clause {
            throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: failure.message])
        }
    }
}

private final class LockedEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ value: String) {
        lock.withLock { values.append(value) }
    }

    var snapshot: [String] {
        lock.withLock { values }
    }
}

@Suite struct EnvironmentLeaseTests {
    @Test func acquireAppliesEveryClause() async {
        let events = LockedEvents()
        let lease = await EnvironmentLease.acquire(
            [.hideDesktopIcons, .suppressOwnActivation],
            using: FakeApplier(events: events))
        #expect(lease.statuses.count == 2)
        #expect(events.snapshot == ["apply:hideDesktopIcons", "apply:suppressOwnActivation"])
        #expect(lease.degradedClauses.isEmpty)
    }

    @Test func releaseRunsInReverseOrder() async throws {
        let events = LockedEvents()
        let lease = await EnvironmentLease.acquire(
            [.hideDesktopIcons, .suppressOwnActivation],
            using: FakeApplier(events: events))
        try await lease.release(using: FakeApplier(events: events))
        #expect(
            events.snapshot == [
                "apply:hideDesktopIcons", "apply:suppressOwnActivation",
                "release:suppressOwnActivation", "release:hideDesktopIcons",
            ])
    }

    @Test func unsupportedClausesAreSkippedOnRelease() async throws {
        let events = LockedEvents()
        let lease = EnvironmentLease(
            clauses: [.hideDesktopIcons, .doNotDisturb],
            statuses: [
                .hideDesktopIcons: .applied,
                .doNotDisturb: .unsupported(reason: "no-public-focus-api"),
            ])
        try await lease.release(using: FakeApplier(events: events))
        // doNotDisturb never applied, so only the icons clause releases.
        #expect(events.snapshot == ["release:hideDesktopIcons"])
        #expect(lease.degradedClauses.count == 1)
    }

    @Test func releaseFailureSkipsNothingAndReports() async {
        let events = LockedEvents()
        let lease = await EnvironmentLease.acquire(
            [.hideDesktopIcons, .suppressOwnActivation],
            using: FakeApplier(events: events))
        let failing = FakeApplier(
            releaseFailure: (clause: .suppressOwnActivation, message: "stuck"),
            events: events)
        await #expect(throws: OCError.self) {
            try await lease.release(using: failing)
        }
        // The first failure is reported, but the earlier clause still
        // released: restore never strands state to report faster.
        #expect(events.snapshot.contains("release:hideDesktopIcons"))
    }
}

@Suite struct EnvironmentJournalTests {
    @Test func reconcileRestoresOnlyUnchangedState() throws {
        let journal = EnvironmentJournal(originalCreateDesktop: true, appliedCreateDesktop: false)
        // Live still matches what the lease applied: restore.
        #expect(journal.reconcile(currentCreateDesktop: false) == true)
        // User changed it after the kill: leave it alone.
        #expect(journal.reconcile(currentCreateDesktop: true) == nil)
        // Nothing ever changed: no-op.
        let noop = EnvironmentJournal(originalCreateDesktop: false, appliedCreateDesktop: false)
        #expect(noop.reconcile(currentCreateDesktop: false) == nil)
    }

    @Test func storeRoundTripsAndClears() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("env-journal-\(UUID().uuidString).json")
        let store = EnvironmentJournalStore(fileURL: url)
        #expect(store.load() == nil)
        let journal = EnvironmentJournal(originalCreateDesktop: true, appliedCreateDesktop: false)
        try store.save(journal)
        #expect(store.load() == journal)
        store.clear()
        #expect(store.load() == nil)
    }
}

@Suite struct LiveEnvironmentApplierTests {
    @Test func desktopWideClausesReportUnsupported() async {
        // No approved mechanism exists for desktop-wide hiding or
        // notification suppression: the live applier says so and
        // journals nothing, instead of mutating Finder state.
        let store = Self.tempStore()
        let applier = LiveEnvironmentApplier(journal: store)
        #expect(
            await applier.apply(.hideDesktopIcons)
                == .unsupported(reason: "desktop-wide-hiding-unavailable"))
        #expect(
            await applier.apply(.doNotDisturb)
                == .unsupported(reason: "no-public-focus-api"))
        #expect(store.load() == nil)
    }

    @Test func releaseClearsStaleJournalWithoutMutating() async throws {
        let store = Self.tempStore()
        try store.save(EnvironmentJournal(originalCreateDesktop: true, appliedCreateDesktop: false))
        let applier = LiveEnvironmentApplier(journal: store)
        try await applier.release(.hideDesktopIcons)
        #expect(store.load() == nil)
    }

    @Test func reconcileClearsStaleJournal() async throws {
        let store = Self.tempStore()
        try store.save(EnvironmentJournal(originalCreateDesktop: true, appliedCreateDesktop: false))
        await LiveEnvironmentApplier.reconcile(store: store)
        #expect(store.load() == nil)
    }

    private static func tempStore() -> EnvironmentJournalStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("env-live-\(UUID().uuidString).json")
        return EnvironmentJournalStore(fileURL: url)
    }
}

@Suite struct DesktopWindowLocatorTests {
    @Test func findsFinderDesktopWindows() {
        let desktop = CGWindowLevelForKey(.desktopWindow)
        let windows = [
            WindowInfo(windowNumber: 10, ownerName: "Finder", layer: desktop),
            WindowInfo(windowNumber: 11, ownerName: "Finder", layer: 0),
            WindowInfo(windowNumber: 12, ownerName: "Safari", layer: desktop),
            WindowInfo(windowNumber: 9, ownerName: "Finder", layer: desktop),
        ]
        // Finder-owned desktop-level windows only, sorted ascending.
        #expect(DesktopWindowLocator.locate(in: windows) == [9, 10])
    }

    @Test func noCandidatesYieldsEmpty() {
        #expect(DesktopWindowLocator.locate(in: []).isEmpty)
        let windows = [WindowInfo(windowNumber: 3, ownerName: "Finder", layer: 0)]
        #expect(DesktopWindowLocator.locate(in: windows).isEmpty)
    }
}

@Suite struct ScrollEventPosterTests {
    @Test func wheelUnitsScaleWithSpeed() {
        #expect(ScrollWheelUnits.wheelUnits(points: 100, speed: 1) == 10)
        #expect(ScrollWheelUnits.wheelUnits(points: 100, speed: 2) == 20)
        #expect(ScrollWheelUnits.wheelUnits(points: 0, speed: 1) == 0)
        #expect(ScrollWheelUnits.wheelUnits(points: -50, speed: 1) == -5)
    }

    @Test func untrustedPosterThrowsDriverError() {
        let poster = LiveScrollWheelPoster(isTrusted: { false })
        do {
            try poster.postScroll(points: 100, horizontally: false)
            Issue.record("untrusted poster posted without throwing")
        } catch let error as OCError {
            #expect(error.code == .scrollDriverUnavailable)
        } catch {
            Issue.record("wrong error type: \(error)")
        }
    }

    @Test func zeroDistancePostsNothing() throws {
        // A trusted poster with zero distance returns without
        // touching the event tap: no throw, no event.
        let poster = LiveScrollWheelPoster(isTrusted: { true })
        try poster.postScroll(points: 0, horizontally: true)
    }
}
