// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CryptoKit
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

package extension DeviceCandidate {
    /// Only paired system audio devices have a stable identity that can be checked twice.
    var adaptationAddress: String? {
        guard systemAudioOnly, controlKey != nil, let address = classicAddress,
              [12, 17].contains(address.utf8.count) else { return nil }
        return SystemBatterySnapshot.normalizedAddress(address)
    }
}

@MainActor @Observable package final class LocalBatteryProfiles {
    private let storage: ProfileStorage<[String]>
    package init(defaults: UserDefaults, directory: URL? = nil) {
        storage = ProfileStorage("localBatteryParts.v1", defaults: defaults, directory: directory)
    }
    @discardableResult package func reload() -> Bool { storage.reload() }

    // No Bluetooth name, raw address, battery value or report is saved in this preference.
    private func key(for address: String) -> String {
        Data(SHA256.hash(data: Data(("HeyBuds/battery/" + address).utf8))).base64EncodedString()
    }

    package func profile(for device: DeviceCandidate) -> SystemBatteryProfile? {
        guard let address = device.adaptationAddress, let fields = storage.records[key(for: address)] else { return nil }
        let parts = Set(fields.compactMap(SystemBatteryProfile.Part.init(rawValue:)))
        guard parts.count == fields.count else { return nil }
        return try? SystemBatteryProfile(localName: device.name, battery: parts)
    }

    @discardableResult package func set(_ profile: SystemBatteryProfile?, for device: DeviceCandidate) -> Bool {
        guard let address = device.adaptationAddress else { return false }
        do {
            try storage.save(profile?.battery.map(\.rawValue).sorted(), for: key(for: address))
            return true
        } catch { return false }
    }
}

package extension AppModel {
    func batteryProfile(for device: DeviceCandidate) -> SystemBatteryProfile? {
        guard device.adaptationAddress != nil else { return nil }
        return catalog.systemBatteryProfile(named: device.name) ?? localBatteries.profile(for: device)
    }

    func canAdapt(_ device: DeviceCandidate) -> Bool {
        device.audioConnected && device.systemAudioOnly && device.visibility != .nonAudio &&
            catalog.systemBatteryProfile(named: device.name) == nil && localBatteries.profile(for: device) == nil
    }
}

package extension SystemBatterySnapshot {
    /// Missing values must stay missing. An aggregate never becomes a left reading.
    var availableParts: Set<SystemBatteryProfile.Part> {
        var result = Set<SystemBatteryProfile.Part>()
        for (slot, reading) in batteries where reading.isCurrent(at: Date()) {
            switch slot {
            case .left: result.insert(aggregate ? .main : .left)
            case .right: if !aggregate { result.insert(.right) }
            case .enclosure: if !aggregate { result.insert(.enclosure) }
            }
        }
        return result
    }
}

/// The wizard is bound to the original device, even when macOS changes the default output.
@MainActor @Observable package final class DeviceAdaptation {
    package enum Step: Equatable {
        case firstRead, disconnect, reconnect, secondRead, review, saved, failed, unavailable
    }
    package let device: DeviceCandidate
    package private(set) var step: Step
    package private(set) var first: BatteryDisplay?
    package private(set) var second: BatteryDisplay?
    package private(set) var profile: SystemBatteryProfile?
    private var initialParts = Set<SystemBatteryProfile.Part>()
    private var generation = 0
    private let app: AppModel
    private let read: (String) async throws -> SystemBatterySnapshot

    package init(device: DeviceCandidate, app: AppModel,
         read: @escaping (String) async throws -> SystemBatterySnapshot = { try await SystemBatterySnapshot.read(address: $0) }) {
        self.device = device
        self.app = app
        self.read = read
        let saved = app.localBatteries.profile(for: device)
        profile = saved
        step = device.adaptationAddress == nil ? .unavailable : (saved == nil ? .firstRead : .saved)
    }

    private var current: DeviceCandidate? {
        guard let address = device.adaptationAddress else { return nil }
        let matches = (app.candidates + app.hiddenDevices).filter { $0.adaptationAddress == address || $0.id == device.id }
        guard matches.count == 1, let item = matches.first, item.id == device.id,
              item.name == device.name, item.adaptationAddress == address,
              app.catalog.systemBatteryProfile(named: item.name) == nil else { return nil }
        if app.hiddenDevices.contains(where: { $0.id == item.id }) {
            // A paired device of unknown class loses its audio route on disconnect.
            // Its hidden record can establish the disconnect but never a reconnect.
            guard [.disconnect, .reconnect].contains(step), device.visibility == .unknown,
                  item.visibility == .unknown, item.audioRoute == nil,
                  !app.isManuallyHidden(item.id) else { return nil }
        }
        return item
    }

    package var connected: Bool { current?.audioConnected == true }

    // Opening an already saved profile does not count as a new verification.
    var resultForThisRun: String? {
        switch step {
        case .saved: second == nil ? nil : "passed"
        case .failed, .unavailable: "failed"
        default: "stopped"
        }
    }

    package func connectionChanged() {
        guard step != .saved else { return }
        guard let current else {
            // A transient missing record is not evidence of a disconnect.
            if [.firstRead, .secondRead, .review].contains(step) ||
                app.candidates.contains(where: { $0.id == device.id }) ||
                app.hiddenDevices.contains(where: { $0.id == device.id }) { invalidate() }
            return
        }
        switch (step, current.audioConnected) {
        case (.disconnect, false): step = .reconnect
        case (.reconnect, true) where current.automaticallyVisible: step = .secondRead
        case (.firstRead, false), (.secondRead, false), (.review, false): invalidate()
        default: break
        }
    }

    private func invalidate() {
        generation += 1
        profile = nil
        step = .failed
    }

    package func restart() {
        guard step != .saved else { return }
        generation += 1
        first = nil
        second = nil
        profile = nil
        initialParts = []
        step = .firstRead
    }

    package func measure() async {
        let stage = step
        guard !Task.isCancelled, stage == .firstRead || stage == .secondRead else { return }
        guard connected, let address = device.adaptationAddress else { invalidate(); return }
        generation += 1
        let request = generation
        let reading = try? await read(address)
        guard !Task.isCancelled, request == generation, stage == step else { return }
        guard connected, let reading else { invalidate(); return }
        let fields = reading.availableParts
        if stage == .firstRead { initialParts = fields }
        let common = stage == .firstRead ? fields : fields.intersection(initialParts)
        guard let proposed = try? SystemBatteryProfile(localName: device.name, battery: common) else {
            step = .unavailable
            return
        }
        let display = BatteryDisplay(profile: proposed, snapshot: reading)
        if stage == .firstRead {
            first = display
            step = .disconnect
        } else {
            profile = proposed
            second = display
            step = .review
        }
    }

    package func save() {
        guard step == .review, let profile else { return }
        guard connected, let second, second.hasEarbudReading,
              second.items.allSatisfy({ $0.reading?.isCurrent(at: Date()) == true }) else { invalidate(); return }
        guard app.localBatteries.set(profile, for: device) else { invalidate(); return }
        step = .saved
    }

    @discardableResult package func remove() -> Bool {
        step == .saved && app.localBatteries.set(nil, for: device)
    }
}
