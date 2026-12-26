// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
import HeyBudsBluetooth
@testable import HeyBudsKit

@Test @MainActor func lifetimeLocksRepresentRunningApplicationsNotStaleFiles() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    for kind in [SessionLease.Kind.application, .helper] {
        #expect(SessionLease.status(kind, directory: directory) == .free)
        var owner = SessionLease(kind, directory: directory)
        try #require(owner != nil)
        #expect(SessionLease.status(kind, directory: directory) == .held(ProcessInfo.processInfo.processIdentifier))
        #expect(SessionLease(kind, directory: directory) == nil)
        owner = nil
        #expect(SessionLease.status(kind, directory: directory) == .free)
    }
}

@Test @MainActor func unreadableHandoffFilesAreNotMisreportedAsActiveSetup() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data([1]).write(to: directory)
    let handoff = ControlHandoff(directory: directory)
    #expect(!handoff.requested)
    #expect(handoff.storageUnavailable && !handoff.takeControl())
}

@Test @MainActor func staleSetupWaiterCannotTakeOverTheNextRequest() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let handoff = ControlHandoff(directory: directory)
    var blocker = SessionLease(.controller, directory: directory)
    try #require(blocker != nil)
    let early = Task { await handoff.beginSetup() }
    for _ in 0..<50 where !handoff.requested { try await Task.sleep(for: .milliseconds(5)) }
    try #require(handoff.requested)
    handoff.endSetup()
    blocker = nil
    #expect(await handoff.beginSetup())
    #expect(await early.value == false)
    #expect(handoff.hasControl && handoff.requested)
    handoff.endSetup()
    #expect(!handoff.hasControl && !handoff.requested)
}
