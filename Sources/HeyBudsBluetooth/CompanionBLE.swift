// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

enum QCYRead: String, CaseIterable {
    case firmware = "0007", battery = "0008", status = "1002"
}

@MainActor protocol QCYReader: EarbudTransport {
    var qcyProfile: QCYProfile? { get }
    func readQCY(_ key: QCYRead) async throws -> Data
}

extension BLEControlProfile {
    static let qcy = Self(service: QCYProfile.service, write: "1001", notify: "1002", bmapSegmentation: false)
    var singleFrame: Bool { [Self.vivoTWS5.service, Self.baseus.service, Self.qcy.service].contains(service) }
}

/// Includes already-connected peers in the same decision as newly seen ones.
/// A peripheral advertising more than once is still one candidate. An identical
/// name from a second address must not silently redirect a controller.
struct BLECandidates {
    private var possible = Set<UUID>()
    private var verified: UUID?
    private var excluded = Set<UUID>()
    let name: String
    let service: String
    let qcy: QCYProfile?
    private let baseus: BaseusProfile?

    init(name: String, profile: BLEControlProfile) {
        self.name = name
        service = profile.service
        qcy = service == QCYProfile.service ? QCYProfile.named(name) : nil
        baseus = service == BaseusProfile.service ? BaseusProfile.named(name) : nil
    }
    var ambiguous: Bool { possible.count > 1 }
    var unique: UUID? { ambiguous ? nil : verified }
    mutating func reset() { possible.removeAll(); excluded.removeAll(); verified = nil }

    // A cached Classic alias on an already-connected GATT peer counts
    // against uniqueness, but does not establish an advertising identity.
    func conflicts(with other: String?) -> Bool {
        if let baseus, let other { return BaseusProfile.named(other) == baseus }
        return nameMatches(other)
    }

    func nameMatches(_ other: String?) -> Bool {
        guard let other, !other.isEmpty else { return false }
        if let baseus {
            return baseus.advertisingNames.contains { $0.caseInsensitiveCompare(other) == .orderedSame }
        }
        if qcy != nil {
            let key = EarbudFamily.normalize(name), actual = EarbudFamily.normalize(other)
            return actual == key || actual == key + "app"
        }
        if other.caseInsensitiveCompare(name) == .orderedSame { return true }
        guard service == JBLProfile.service, let jbl = JBLProfile.named(name), jbl.usesBLE else { return false }
        return JBLProfile.named(other) == jbl
    }

    /// Non-QCY callers have already filtered for the exact advertised GATT
    /// service. QCY can advertise a different UUID, so checks are explicit.
    @discardableResult mutating func include(_ id: UUID, name: String?, services: Set<String>, manufacturer: Data? = nil) -> Bool {
        guard !excluded.contains(id) else { return false }
        if let qcy {
            if qcy == .crossky, manufacturer?.starts(with: [0x1C, 0x52, 0x4D, 0x4A]) == true {
                // Strong manufacturer evidence supersedes a cached name.
                excluded.insert(id)
                if verified == id { verified = nil }
                if nameMatches(name) { possible.insert(id) }
                return false
            }
            if !qcy.matches(name: name, manufacturer: manufacturer, services: services) {
                // A C50S companion can advertise the name before the service
                // list. Count it as a conflict, never as sufficient proof.
                if nameMatches(name), qcy == .crossky || (services.contains(service) && manufacturer == nil) {
                    possible.insert(id)
                }
                return false
            }
        } else {
            guard service != QCYProfile.service, services.contains(service) else { return false }
            guard nameMatches(name) else {
                if conflicts(with: name) { possible.insert(id) }
                return false
            }
        }
        possible.insert(id)
        verified = id
        return true
    }
}
