// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CoreBluetooth
import CryptoKit
import HeyBudsProtocol

/// The local wizard only considers a unique, already system-connected peer.
/// A subsequent open must resolve the same peripheral and service again.
package struct AttachedBLE: Equatable, Sendable {
    package let key: String
    package let services: [LocalService]

    static func digest(_ id: UUID) -> String {
        Data(SHA256.hash(data: Data(("HeyBuds/BLE/v1/" + id.uuidString).utf8))).base64EncodedString()
    }
    static func resolve(name: String, inventory: [(LocalService, UUID, String?)]) -> Self? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let matched = inventory.filter { $0.0.isBLE && $0.2?.caseInsensitiveCompare(name) == .orderedSame }
        let ids = Set(matched.map { $0.1 })
        let routes = Set(matched.map { $0.0 })
        guard ids.count == 1, let id = ids.first, routes.filter({ $0.family != nil }).count <= 1 else { return nil }
        return Self(key: digest(id), services: LocalService.allCases.filter(routes.contains))
    }
    @MainActor static func lookup(_ name: String, central: CBCentralManager) -> Self? {
        guard central.state == .poweredOn else { return nil }
        let inventory = LocalService.allCases.filter(\.isBLE).flatMap { route in
            central.retrieveConnectedPeripherals(withServices: [CBUUID(string: route.uuid)]).map {
                (route, $0.identifier, $0.name)
            }
        }
        return resolve(name: name, inventory: inventory)
    }
    @MainActor package static func connected(name: String) async -> Self? {
        let observer = BLEStateObserver()
        let central = CBCentralManager(delegate: observer, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        defer { central.delegate = nil; withExtendedLifetime(observer) {} }
        for _ in 0..<20 {
            guard !Task.isCancelled else { return nil }
            if central.state != .unknown && central.state != .resetting { return lookup(name, central: central) }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        return nil
    }
}

private final class BLEStateObserver: NSObject, CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {}
}

extension BLEControlProfile {
    static let volume = BLEControlProfile(service: LocalService.volume.uuid, write: "2B7E", notify: "2B7D", bmapSegmentation: false)
    static let battery = BLEControlProfile(service: LocalService.battery.uuid, write: "", notify: "2A19", bmapSegmentation: false)

    package static func local(_ service: LocalService) -> Self? {
        switch service {
        case .opoBLE: .oppo
        case .jbl: .jbl
        case .volume: .volume
        case .battery: .battery
        default: nil
        }
    }
    var standardRead: Bool { service == Self.volume.service || service == Self.battery.service }
}

@MainActor protocol StandardReader: EarbudTransport {
    func readStandardValue() async throws -> Data
}
