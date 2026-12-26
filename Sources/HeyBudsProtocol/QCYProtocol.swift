// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public enum QCYProfile: String, Sendable {
    case crossky, melo
    public static func named(_ name: String) -> Self? {
        switch EarbudFamily.normalize(name) {
        case "qcycrosskyc50s": .crossky
        case "qcymelobudspro": .melo
        default: nil
        }
    }
    package var modelID: String { self == .crossky ? "qcy:crossky-c50s" : "qcy:melobuds-pro" }
    package static let service = "A001"
    package static let promptLevels: Set<UInt8> = [6, 10, 12]

    /// C50S advertises FEE8 instead of its control service. The companion
    /// name is mandatory. MeloBuds Pro identifies itself in manufacturer data.
    package func matches(name: String?, manufacturer: Data?, services: Set<String>) -> Bool {
        let key = name.map(EarbudFamily.normalize) ?? ""
        switch self {
        case .crossky:
            guard ["qcycrosskyc50s", "qcycrosskyc50sapp"].contains(key),
                  !services.isDisjoint(with: ["FEE8", Self.service]) else { return false }
            return manufacturer?.starts(with: [0x1C, 0x52, 0x4D, 0x4A]) != true
        case .melo:
            guard let manufacturer, manufacturer.count >= 10,
                  manufacturer.starts(with: [0x1C, 0x52, 0x4D, 0x4A]) else { return false }
            return key.isEmpty || ["qcymelobudspro", "qcymelobudsproapp"].contains(key)
        }
    }

    package func battery(_ data: Data) throws -> [BatterySlot: BatteryReading] {
        guard data.count == 3 else { throw ProtocolError.invalidPayload }
        var result: [BatterySlot: BatteryReading] = [:]
        for (slot, raw) in zip([BatterySlot.left, .right, .enclosure], data) {
            let pct = self == .melo ? raw & 0x7F : raw
            guard pct <= 100 else { throw ProtocolError.invalidPayload }
            if pct == 0 && (self == .crossky || slot == .enclosure) { continue }
            result[slot] = BatteryReading(percent: Int(pct), charging: self == .melo && raw & 0x80 != 0)
        }
        return result
    }

    package static func firmware(_ bytes: Data) -> String? {
        guard bytes.count == 6, !bytes.contains(255) else { return nil }
        let versions = [bytes.prefix(3), bytes.suffix(3)].map { $0.map(String.init).joined(separator: ".") }
        return versions[0] == versions[1] ? versions[0] : versions.joined(separator: " / ")
    }
}

package struct QCYReport {
    package enum Field: UInt8 {
        case game = 0x09, noise = 0x17, prompt = 0x1D, spatial = 0x2D
        package var query: Data { Data([0xFF, 3, 0xFE, 1, rawValue]) }
    }
    package let fields: [Field: [UInt8]]

    package init?(_ data: Data, profile: QCYProfile) {
        let bytes = Array(data)
        guard bytes.count >= 4, bytes.count <= 252, bytes[0] == 0xFF, bytes.count == Int(bytes[1]) + 2 else { return nil }
        var result = [Field: [UInt8]]()
        var seen = Set<UInt8>()
        var offset = 2
        while offset < bytes.count {
            guard offset + 2 <= bytes.count, seen.insert(bytes[offset]).inserted else { return nil }
            let end = offset + 2 + Int(bytes[offset + 1])
            guard end <= bytes.count else { return nil }
            if let key = Field(rawValue: bytes[offset]) {
                let value = Array(bytes[(offset + 2)..<end])
                if Self.supports(key, value, profile: profile) { result[key] = value }
            }
            offset = end
        }
        fields = result
    }

    private static func supports(_ field: Field, _ bytes: [UInt8], profile: QCYProfile) -> Bool {
        switch field {
        case .game: return bytes == [1] || bytes == [2]
        case .spatial: return profile == .crossky && (bytes == [0] || bytes == [1])
        case .prompt:
            return profile == .crossky && bytes.count == 2 && QCYProfile.promptLevels.contains(bytes[0]) && bytes[1] == 16
        case .noise:
            guard profile == .melo, bytes.count == 3 else { return false }
            switch bytes[0] {
            case 1: return (1...5).contains(bytes[1]) && bytes[2] <= (bytes[1] < 4 ? 2 : 0)
            case 2: return bytes == [2, 0, 0]
            case 3: return bytes == [3, 2, 0] || (bytes[1] == 1 && (1...6).contains(bytes[2]))
            default: return false
            }
        }
    }
    package static func encode(_ field: Field, _ bytes: [UInt8], profile: QCYProfile) throws -> Data {
        guard supports(field, bytes, profile: profile) else { throw ProtocolError.unsupported }
        return Data([0xFF, UInt8(bytes.count + 2), field.rawValue, UInt8(bytes.count)] + bytes)
    }
    package func update(_ state: inout DeviceState, only requested: Field? = nil) {
        let fields = requested.map { key in self.fields.filter { $0.key == key } } ?? self.fields
        if let game = fields[.game] { state.switches[6] = game == [1] }
        if let spatial = fields[.spatial] { state.switches[0x1B] = spatial == [1] }
        if fields[.game] != nil || fields[.spatial] != nil || fields[.prompt] != nil { state.observedQueries.insert(Command.switches) }
        if let prompt = fields[.prompt] { state.promptVolume = prompt[0] }
        if let noise = fields[.noise] {
            state.noise = [UInt8(1): .anc, 2: .off, 3: .transparency][noise[0]]
            state.observedQueries.insert(Command.noise)
        }
    }
}
