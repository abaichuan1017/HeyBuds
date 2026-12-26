// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Air Pro 4+ reports GAIA 3 and accepts GAIA 4 queries. The common SPP
/// endpoint is not model evidence. Require the TW700 firmware reply first.
package enum EarFunQuery: UInt16, CaseIterable {
    case firmware = 0x0309, left = 0x0306, right = 0x0307, enclosure = 0x0317
    case ambient = 0x0315, game = 0x0313, dual = 0x0326

    package var request: Data { Data([0xFF, 4, 0, 0, 0, 10, 3, UInt8(truncatingIfNeeded: rawValue)]) }
    package func change(_ value: UInt8) throws -> Data {
        guard (self == .ambient && value <= 2) || (self == .game && value <= 1) else { throw ProtocolError.unsupported }
        return Data([0xFF, 4, 0, 1, 0, 10, 3, UInt8(truncatingIfNeeded: rawValue - 1), value])
    }
}

package struct EarFunReply: Equatable {
    package let query: EarFunQuery
    package let status: UInt8
    package let value: [UInt8]
    package static let modes: [UInt8: NoiseMode] = [0: .off, 1: .anc, 2: .transparency]

    package func apply(to state: inout DeviceState) throws {
        guard status == 0 else { throw ProtocolError.rejected(status) }
        if query == .firmware {
            let version = value.prefix { $0 != 0 }
            guard value.dropFirst(version.count).allSatisfy({ $0 == 0 }),
                  let text = String(bytes: version, encoding: .ascii),
                  text.range(of: #"^TW700_[0-9]{8}_v[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil else { throw ProtocolError.unsupported }
            state.firmware = String(text.split(separator: "v").last ?? "")
            state.productID = "TW700"
            state.observedQueries.insert(Command.firmware)
            return
        }
        guard value.count == 1, let byte = value.first else { throw ProtocolError.invalidPayload }
        switch query {
        case .left, .right, .enclosure:
            let slot: BatterySlot = query == .left ? .left : query == .right ? .right : .enclosure
            state.batteries[slot] = (1...100).contains(byte) ? BatteryReading(percent: Int(byte)) : nil
            if !state.batteries.isEmpty { state.observedQueries.insert(Command.battery) }
        case .ambient:
            guard let mode = Self.modes[byte] else { throw ProtocolError.invalidPayload }
            state.noise = mode
            state.observedQueries.insert(Command.noise)
        case .dual, .game:
            guard byte <= 1 else { throw ProtocolError.invalidPayload }
            state.switches[query == .dual ? 0x11 : 6] = byte == 1
            state.observedQueries.insert(Command.switches)
        case .firmware: break
        }
    }
}

package struct EarFunCodec {
    private var bytes: [UInt8] = []
    package init() {}
    package mutating func feed(_ data: Data) -> [EarFunReply] {
        bytes.append(contentsOf: data)
        var index = 0
        var result: [EarFunReply] = []
        while index + 8 <= bytes.count {
            guard bytes[index] == 0xFF, (3...4).contains(bytes[index+1]), bytes[index+2] == 0,
                  bytes[index+4] == 0, bytes[index+5] == 0x0A, bytes[index+6] == 0x83 else {
                index += 1
                continue
            }
            let count = Int(bytes[index+3])
            guard (1...64).contains(count) else { index += 1; continue }
            let end = index + 8 + count
            guard end <= bytes.count else { break }
            if let query = EarFunQuery(rawValue: 0x0300 | UInt16(bytes[index+7])) {
                result.append(.init(query: query, status: bytes[index+8], value: Array(bytes[(index+9)..<end])))
            }
            index = end
        }
        if index != 0 { bytes.removeFirst(index) }
        return result
    }
}
