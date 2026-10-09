import Foundation

extension QAOModel {
    func ensureTicker() {
        if ticker == nil, !deadlines.isEmpty {
            lastExpirationCheck = Date()
            ticker = Task { [weak self] in await self?.tick() }
        }
    }

    func restartTickerIfNeeded() {
        ticker?.cancel()
        ticker = nil
        ensureTicker()
    }

    func stopTickerIfEmpty() {
        if items.isEmpty {
            ticker?.cancel()
            ticker = nil
        }
    }

    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            closeExpired(now: Date())
            if items.isEmpty {
                ticker?.cancel()
                ticker = nil
                return
            }
        }
    }

    /// Closes expired cards, pausing hover, keyboard focus and drag (QAO-08).
    /// The clock is explicit so lifetime checks need no wall-clock sleep.
    public func closeExpired(now: Date) {
        let elapsed = max(now.timeIntervalSince(lastExpirationCheck), 0)
        lastExpirationCheck = now
        for item in items {
            if panelKey || hovering.contains(item.id) || activeDrags.values.contains(item.id) {
                deadlines[item.id] = deadlines[item.id]?.addingTimeInterval(elapsed)
                continue
            }
            if let deadline = deadlines[item.id], deadline <= now { close(id: item.id) }
        }
    }
}
