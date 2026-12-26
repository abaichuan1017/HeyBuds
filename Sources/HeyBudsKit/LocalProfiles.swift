// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CryptoKit
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

package extension DeviceCandidate {
    /// System-only devices and devices with a proprietary service but no
    /// catalog model use the same stable identity, independent of nickname.
    var controlKey: String? {
        guard visibility != .nonAudio, let address = classicAddress.flatMap(SystemBatterySnapshot.normalizedAddress),
              address != String(repeating: "0", count: 12), address != String(repeating: "f", count: 12) else { return nil }
        return Data(SHA256.hash(data: Data(("HeyBuds/controls/v1/" + address).utf8))).base64EncodedString()
    }

    mutating func addEndpoints(peer: String, services: [LocalService]) {
        var routes = localServices.filter { !$0.isBLE }
        let safe = services.filter { service in
            guard service.isBLE else { return false }
            guard let vendor = service.family else { return true }
            return permitsVendorBLE && (family == nil || family == vendor) &&
                advertisedControlFamilies.isSubset(of: [vendor]) &&
                routes.allSatisfy { $0.family == nil || $0.family == vendor }
        }
        guard !safe.isEmpty else { return }
        blePeer = peer
        let fastPair = routes.contains(.fastPair)
        routes.removeAll { $0 == .fastPair }
        routes += safe.filter { $0 != .battery }
        if fastPair { routes.append(.fastPair) }
        if safe.contains(.battery) { routes.append(.battery) }
        localServices = routes
    }
}

@MainActor @Observable package final class LocalProfiles {
    private let storage: ProfileStorage<Data>
    @ObservationIgnored private var decoded: [String: (Data, LocalProfile)] = [:]
    package init(_ defaults: UserDefaults, directory: URL? = nil) {
        storage = ProfileStorage("localControls.v1", defaults: defaults, directory: directory)
    }
    @discardableResult package func reload() -> Bool {
        guard storage.reload() else { return false }
        decoded.removeAll()
        return true
    }
    package func saved(for device: DeviceCandidate) -> LocalProfile? {
        guard let id = device.controlKey, let data = storage.records[id], data.count <= 16384 else { return nil }
        if let (snapshot, profile) = decoded[id], snapshot == data { return profile }
        guard let profile = try? JSONDecoder().decode(LocalProfile.self, from: data), profile.valid else { return nil }
        decoded[id] = (data, profile)
        return profile
    }
    @discardableResult package func set(_ profile: LocalProfile?, for device: DeviceCandidate) -> Bool {
        guard let id = device.controlKey else { return false }
        do {
            if let profile {
                guard device.localServices.contains(profile.service), profile.valid,
                      !profile.service.isBLE || profile.peer == device.blePeer else { return false }
                let data = try JSONEncoder().encode(profile)
                guard data.count <= 16384 else { return false }
                try storage.save(data, for: id)
            } else {
                try storage.save(nil, for: id)
                decoded[id] = nil
            }
            return true
        } catch { return false }
    }
}

package extension AppModel {
    var localSession: LocalSession? { _ = revision; return session?.local }
    func unlisted(_ device: DeviceCandidate) -> Bool {
        if device.systemAudioOnly { return true }
        let resolved = device.model(in: catalog)
        if let resolved, !resolved.raw["familyOnly"].enabled { return false }
        if device.id == selectedID, ready, session?.local == nil, let model,
           catalog.model(id: model.id) != nil, !model.raw["familyOnly"].enabled { return false }
        return true
    }
    func applicableProfile(_ device: DeviceCandidate) -> LocalProfile? {
        guard device.automaticallyVisible, unlisted(device), let profile = localProfiles.saved(for: device),
              device.localServices.contains(profile.service),
              !profile.service.isBLE || device.blePeer == profile.peer else { return nil }
        return profile
    }
    func supportsConnection(_ device: DeviceCandidate) -> Bool {
        !device.systemAudioOnly || applicableProfile(device) != nil
    }
    func matchesForLearning(_ original: DeviceCandidate) -> Bool {
        guard let current = candidate, current.id == original.id, let key = original.controlKey,
              current.controlKey == key, current.automaticallyVisible, current.audioConnected,
              candidates.lazy.filter({ $0.controlKey == key }).prefix(2).count == 1 else { return false }
        return unlisted(current)
    }
}
