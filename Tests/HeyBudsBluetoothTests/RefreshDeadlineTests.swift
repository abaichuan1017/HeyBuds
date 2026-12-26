// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@Test func radioRefreshSleepsUntilAReadOrBatteryExpiryIsDue() {
    let now = Date(timeIntervalSince1970: 12_345)
    #expect(RefreshDeadline.delay(queries: [(now, 40), (now, 60), (now, 90)], batteries: [:], now: now) == 40)
    #expect(RefreshDeadline.delay(queries: [(now, 10), (now, 5), (now, 20)], batteries: [:], now: now) == 5)
    let battery: [BatterySlot: BatteryReading] = [.right: .init(percent: 30, updatedAt: now.addingTimeInterval(-116))]
    #expect(RefreshDeadline.delay(queries: [(now, 40)], batteries: battery, now: now) == 4)
    #expect(RefreshDeadline.delay(queries: [(.distantPast, 90)], batteries: battery, now: now) == 0.15)
}

@Test @MainActor func radioDeadlineRespondsToStateChangesWithoutCancellingTheExchange() async throws {
    let timer = RefreshDeadline()
    var started = false
    let work = Task { @MainActor in
        started = true
        try await timer.wait(2)
        return !Task.isCancelled
    }
    while !started { await Task.yield() }
    let stamp = ContinuousClock.now
    timer.wake()
    #expect(try await work.value)
    #expect(stamp.duration(to: .now) < .seconds(1))
    let stopped = Task { try await timer.wait(2) }
    await Task.yield()
    stopped.cancel()
    await #expect(throws: CancellationError.self) { try await stopped.value }
}
