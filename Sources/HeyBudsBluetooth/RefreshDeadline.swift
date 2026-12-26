// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

/// A state change can shorten a sleeping deadline. It cannot cancel a radio
/// exchange in progress, which would invalidate a request without an ID.
@MainActor final class RefreshDeadline {
    private var sleeper: Task<Void, Error>?
    private var generation = UUID()
    func wake() { sleeper?.cancel() }

    func wait(_ seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let token = UUID()
        generation = token
        let task = Task {
            try await Task.sleep(for: .seconds(max(0.15, seconds)), tolerance: .milliseconds(80))
        }
        sleeper = task
        defer { if generation == token { sleeper = nil } }
        await withTaskCancellationHandler(operation: { _ = await task.result }, onCancel: { task.cancel() })
        try Task.checkCancellation()
    }

    /// A date in the distant past means a notification requested a new read.
    /// Coalesce near-simultaneous changes without a repeating idle timer.
    nonisolated static func delay(queries: [(last: Date, interval: TimeInterval)],
                                  batteries: [BatterySlot: BatteryReading], now: Date = Date()) -> TimeInterval {
        let next = queries.reduce(120.0) { min($0, $1.interval - now.timeIntervalSince($1.last)) }
        let expiry = batteries.values.reduce(next) { min($0, 120 - now.timeIntervalSince($1.updatedAt)) }
        return max(0.15, expiry)
    }
}
