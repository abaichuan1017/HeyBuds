// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import HeyBudsBluetooth

/// The notification carries no identifier or command. Only a held filesystem
/// lock can pause a controller. A second lock protects the radio during handoff.
@MainActor final class ControlHandoff {
    let directory: URL
    private var request: SessionLease?
    private var generation = UUID()
    private var controller: SessionLease?
    private var distributed: NSObjectProtocol?
    private var termination: NSObjectProtocol?
    private static let changed = Notification.Name("local.heybuds.setup.changed")

    init(directory: URL) { self.directory = directory }

    func observe(_ notify: @escaping @MainActor () -> Void) {
        guard distributed == nil else { return }
        distributed = DistributedNotificationCenter.default().addObserver(
            forName: Self.changed, object: nil, queue: .main
        ) { _ in Task { @MainActor in notify() } }
        termination = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { event in
            guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == AppIdentity.helperID else { return }
            Task { @MainActor in notify() }
        }
    }

    func stopObserving() {
        if let distributed { DistributedNotificationCenter.default().removeObserver(distributed) }
        if let termination { NSWorkspace.shared.notificationCenter.removeObserver(termination) }
        distributed = nil
        termination = nil
    }

    private func signal() {
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    var requested: Bool {
        if case .held = SessionLease.status(.setup, directory: directory) { return true }
        return false
    }
    var storageUnavailable: Bool {
        SessionLease.status(.setup, directory: directory) == .unavailable ||
            SessionLease.status(.controller, directory: directory) == .unavailable
    }
    var hasControl: Bool { controller != nil }

    func takeControl() -> Bool {
        if controller == nil { controller = SessionLease(.controller, directory: directory) }
        return controller != nil
    }
    func releaseControl() { controller = nil }

    func beginSetup() async -> Bool {
        guard request == nil else { return false }
        request = SessionLease(.setup, directory: directory)
        guard request != nil else { return false }
        let intent = UUID()
        generation = intent
        signal()
        for _ in 0..<50 {
            guard !Task.isCancelled, generation == intent else { break }
            if takeControl() { return true }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
        }
        if generation == intent { endSetup() }
        return false
    }

    func endSetup() {
        releaseControl()
        guard request != nil else { return }
        generation = UUID()
        request = nil
        signal()
    }
}
