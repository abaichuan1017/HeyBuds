// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CryptoKit
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

extension DeviceCandidate {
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

@MainActor @Observable final class LocalProfiles {
    private let defaults: UserDefaults
    private let key = "localControls.v1"
    private var records: [String: Data]
    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        records = defaults.dictionary(forKey: key) as? [String: Data] ?? [:]
    }
    func saved(for device: DeviceCandidate) -> LocalProfile? {
        guard let id = device.controlKey, let data = records[id], data.count <= 16384,
              let profile = try? JSONDecoder().decode(LocalProfile.self, from: data), profile.valid else { return nil }
        return profile
    }
    func set(_ profile: LocalProfile?, for device: DeviceCandidate) {
        guard let id = device.controlKey else { return }
        if let profile {
            guard device.localServices.contains(profile.service), profile.valid,
                  !profile.service.isBLE || profile.peer == device.blePeer,
                  let data = try? JSONEncoder().encode(profile), data.count <= 16384 else { return }
            records[id] = data
        } else { records[id] = nil }
        defaults.set(records, forKey: key)
    }
}

extension AppModel {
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
              candidates.filter({ $0.controlKey == key }).count == 1 else { return false }
        return unlisted(current)
    }
}
