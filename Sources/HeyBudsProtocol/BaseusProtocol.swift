// SPDX-License-Identifier: GPL-3.0-or-later
// Interoperability facts: elaxptr/baseus-desktop, afa90bd, docs/protocol.
// A GATT notification is one complete packet. Never join adjacent plain frames.
import Foundation

public enum BaseusProfile: String, CaseIterable, Sendable {
    case pro = "bp1-pro-anc", ultra = "bp1-ultra", bc1, mc1
    public static let service = "53527AA4-29F7-AE11-4E74-997334782568"
    public static let write = "EE684B1A-1E9B-ED3E-EE55-F894667E92AC"
    public static let notify = "654B749C-E37F-AE1F-EBAB-40CA133E3690"
    public var modelID: String { "baseus:" + rawValue }
    public var name: String {
        switch self {
        case .pro: return "Baseus Bass BP1 Pro ANC"
        case .ultra: return "Baseus Bass BP1 Ultra"
        case .bc1: return "Baseus Bass BC1"
        case .mc1: return "Baseus Bowie MC1"
        }
    }
    // The Ultra also has a same-name Fast Pair peer. Require the service as
    // well as the model; the service alone is shared by all four models.
    public var advertisingNames: [String] {
        switch self {
        case .pro: return ["Bass BP1 Pro", "Bass BP1 Pro ANC", "Baseus Bass BP1 Pro", name]
        case .ultra: return ["BP1 Ultra"]
        case .bc1: return ["Bass BC1"]
        case .mc1: return ["Bowie MC1"]
        }
    }
    private static let index = EarbudFamily.nameIndex(allCases) { profile in
        [profile.name] + profile.advertisingNames + (profile == .ultra ? ["Bass BP1 Ultra"] : [])
    }
    public static func named(_ name: String) -> Self? { index[EarbudFamily.normalize(name)] }

    package var batteryRequest: Data? {
        switch self {
        case .pro: return nil // Subscription-triggered battery reports.
        case .ultra: return Self.ultraPacket(2)
        case .bc1, .mc1: return Data([0xBA, 2])
        }
    }

    // CRC-16/MODBUS is serialized high byte first here.
    private static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var value: UInt16 = 0xFFFF
        for byte in bytes {
            value ^= UInt16(byte)
            for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xA001) }
        }
        return value
    }

    package static func ultraPacket(_ opcode: UInt8, write: [UInt8] = []) -> Data {
        precondition(write.count <= 2)
        let frame: [UInt8] = [0x78, 0x9C, 0, UInt8(10 + write.count), 2, write.isEmpty ? 1 : 3,
                              UInt8(1 + write.count), opcode] + write
        let crc = checksum(frame[...])
        return Data(frame + [UInt8(crc >> 8), UInt8(truncatingIfNeeded: crc)])
    }

    package func decode(_ data: Data) -> BaseusReport? {
        guard (3...15).contains(data.count) else { return nil }
        let bytes = Array(data)
        let command: UInt8, body: [UInt8]
        if self == .ultra {
            guard bytes.count >= 11, bytes.starts(with: [0x78, 0x9C, 0, UInt8(bytes.count), 2, 1]),
                  Int(bytes[6]) == bytes.count - 9,
                  Self.checksum(bytes.dropLast(2)) == UInt16(bytes[bytes.count-2]) << 8 | UInt16(bytes[bytes.count-1])
            else { return nil }
            command = bytes[7]
            body = Array(bytes.dropFirst(8).dropLast(2))
        } else {
            guard bytes[0] == 0xAA else { return nil }
            command = bytes[1]
            body = Array(bytes.dropFirst(2))
        }
        switch command {
        case 2:
            guard body.count == 4, body[1] == 0, body[3] == 1, body[0] <= 100, body[2] <= 100 else { return nil }
            return .buds(body[0], body[2])
        case 0x27:
            guard self != .bc1, body.count == 2, body[0] <= 100, body[1] <= 1 else { return nil }
            return .enclosure(body[0], body[1] == 1)
        case 0x19 where self != .pro:
            guard body.count == 5, body[0] == 1, body[1] == body[3], body[2] == body[4],
                  body[1] > 0, body[1] >> 4 <= 9, body[1] & 15 <= 9 else { return nil }
            return .firmware("\(body[1] >> 4).\(body[1] & 15).\(body[2])")
        case 0x33 where self == .ultra:
            guard body.count == 4, let mode = [UInt8(0): NoiseMode.off, 1: .anc, 2: .transparency][body[0]],
                  (1...5).contains(body[1]) || [0x65,0x66,0x67,0x68,0x6C].contains(body[1]),
                  (1...2).contains(body[2]), (1...5).contains(body[3]) else { return nil }
            return .noise(mode, anc: body[1], transparency: body[2])
        case 0x23 where self != .pro:
            guard body.count == 1, body[0] <= 1 else { return nil }
            return .game(body[0] == 1)
        case 0x42 where self == .pro:
            // Only the independent query carries the current preset. Preset
            // 03 is speculative; the 43 echo cannot confirm a setting.
            guard body.count == 1, body[0] <= 2 else { return nil }
            return .preset(body[0])
        case 0x43 where self == .pro:
            // Seen on a unit where writes had no effect. Fail closed.
            return body == [0x0C,0] ? .rejected(command) : nil
        case 0x34, 0x24:
            guard self == .ultra, body == [0x0B] else { return nil }
            return .rejected(command)
        default: return nil
        }
    }
}

package enum BaseusReport: Equatable, Sendable {
    case buds(UInt8, UInt8), enclosure(UInt8, Bool), firmware(String)
    case noise(NoiseMode, anc: UInt8, transparency: UInt8), game(Bool), preset(UInt8), rejected(UInt8)
}
