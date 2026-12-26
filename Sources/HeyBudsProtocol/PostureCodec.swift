// SPDX-License-Identifier: GPL-3.0-or-later
// Wire reference: TIANLI0/EncoDeck 93637fd, docs/PROTOCOL_FINDINGS.md §5.5.
// Keep these out of the generic probe, startup queries and switch polling.
import Foundation

package struct PostureDuration: Equatable, Sendable {
    package var upright = 0, mild = 0, deep = 0
    package var down: Int { mild + deep }
    package var worn: Int { upright + down }
    package init() {}
    package mutating func add(_ other: Self) {
        upright += other.upright
        mild += other.mild
        deep += other.deep
    }
}

package enum PostureCodec {
    package static let history: UInt16 = 0x0126, calibration: UInt16 = 0x0129
    package static let detection: UInt16 = 0x040D, event: UInt16 = 0x050A
    package static let monitor: UInt8 = 0x22, fatigue: UInt8 = 0x23, exercise: UInt8 = 0x24, tone: UInt8 = 0x3C

    package static func settings(for model: DeviceModel?, state: DeviceState) -> [UInt8] {
        guard let model, model.family == .oppo, model.id == state.productID,
              let version = model.function["spineHealth"].int, [1, 2].contains(version),
              state.supportedCommands?.contains(history) == true else { return [] }
        return [monitor, fatigue, exercise] + (version == 2 ? [tone] : [])
    }

    package static func switches(_ bytes: [UInt8], allowed: [UInt8]) throws -> [UInt8: Bool] {
        guard bytes.count >= 2, bytes[0] == 0, bytes.count == 2 + 2 * Int(bytes[1]) else {
            throw ProtocolError.invalidPayload
        }
        var result: [UInt8: Bool] = [:]
        for offset in stride(from: 2, to: bytes.count, by: 2) {
            let id = bytes[offset], value = bytes[offset+1]
            guard allowed.contains(id), result[id] == nil, value <= 1 else { throw ProtocolError.invalidPayload }
            result[id] = value == 1
        }
        return result
    }

    package static func since(_ date: Date) throws -> [UInt8] {
        guard let seconds = UInt32(exactly: date.timeIntervalSince1970.rounded(.down)) else {
            throw ProtocolError.invalidPayload
        }
        return withUnsafeBytes(of: seconds.littleEndian) { Array($0) } + [0, 0, 0, 0]
    }

    // The final UInt16 is unclassified time. Exclude it from both totals.
    package static func page(_ bytes: [UInt8], from: Date, through: Date) throws -> [Date: PostureDuration] {
        guard bytes.count >= 2, bytes[0] == 3, bytes.count == 2 + 12 * Int(bytes[1]) else {
            throw ProtocolError.invalidPayload
        }
        func word(_ at: Int) -> Int { Int(bytes[at]) | (Int(bytes[at + 1]) << 8) }
        var result: [Date: PostureDuration] = [:]
        for offset in stride(from: 2, to: bytes.count, by: 12) {
            let date = Date(timeIntervalSince1970: Double(word(offset) | (word(offset+2) << 16)))
            guard date >= from, date <= through else { continue }
            var duration = PostureDuration()
            duration.upright = word(offset+4)
            duration.mild = word(offset+6)
            duration.deep = word(offset+8)
            guard duration.worn <= 3600 else { throw ProtocolError.invalidPayload }
            result[date] = duration
        }
        return result
    }
}
