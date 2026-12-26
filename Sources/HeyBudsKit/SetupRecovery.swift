// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol
import HeyBudsBluetooth

/// A reminder only. It cannot reconstruct or send any command. Only the active
/// Helper writes this store, separately from the last verified profile.
@MainActor final class SetupRecovery {
    private let storage: ProfileStorage<[String]>
    private var current: (device: String, control: LocalControl)?

    init(defaults: UserDefaults, directory: URL?) {
        storage = ProfileStorage("setupRecovery.v1", defaults: defaults, directory: directory)
    }

    func reload() { storage.reload() }
    func endTrial() { current = nil }

    func pending(_ key: String?) -> [LocalControl] {
        guard let key else { return [] }
        return (storage.records[key] ?? []).compactMap(LocalControl.init(rawValue:))
    }

    /// Called synchronously before sending the first test write. Never let a
    /// subsequent trial silently clear a reminder from an earlier interruption.
    func begin(_ control: LocalControl, device: String) throws {
        let previous = storage.records[device] ?? []
        current = nil
        guard !previous.contains(control.rawValue) else { return }
        try storage.save(previous + [control.rawValue], for: device)
        current = (device, control)
    }

    func restored(_ control: LocalControl, device: String, manual: Bool = false) throws {
        guard manual || (current?.device == device && current?.control == control) else { return }
        let remaining = (storage.records[device] ?? []).filter { $0 != control.rawValue }
        try storage.save(remaining.isEmpty ? nil : remaining, for: device)
        if current?.device == device && current?.control == control { current = nil }
    }
}
