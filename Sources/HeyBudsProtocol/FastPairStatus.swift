// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Bounded, read-only subset of Google's Fast Pair Message Stream.
/// Drop BLE addresses, nonces, account information and unrecognized messages.
package enum FastPairStatus: Equatable, Sendable {
    case product(String), firmware(String), battery([UInt8]), noise(NoiseMode)

    package static let requestNoise = Data([8, 0x11, 0, 0])

    fileprivate init?(group: UInt8, code: UInt8, bytes: [UInt8]) {
        switch (group, code, bytes.count) {
        case (3, 1, 3):
            self = .product(bytes.map { String(format: "%02X", $0) }.joined())
        case (3, 3, 3):
            guard bytes.allSatisfy({ $0 & 127 <= 100 || $0 & 127 == 127 }) else { return nil }
            self = .battery(bytes)
        case (3, 9, 1...64):
            guard bytes.allSatisfy({ (32...126).contains($0) }) else { return nil }
            self = .firmware(String(decoding: bytes, as: UTF8.self))
        case (8, 0x13, 4):
            let modes: [UInt8: NoiseMode] = [128: .transparency, 64: .adaptive, 32: .off, 8: .anc]
            guard bytes[0] == 2, bytes[1] & ~0xE8 == 0, bytes[2] & ~bytes[1] == 0,
                  let mode = modes[bytes[3]], bytes[3] & bytes[1] != 0 else { return nil }
            self = .noise(mode)
        default: return nil
        }
    }

    package func apply(to state: inout DeviceState) {
        switch self {
        case .product(let id): state.productID = id; state.observedQueries.insert(Command.product)
        case .firmware(let value): state.firmware = value; state.observedQueries.insert(Command.firmware)
        case .noise(let mode): state.noise = mode; state.observedQueries.insert(Command.noise)
        case .battery(let bytes):
            guard bytes.count == 3 else { return }
            for (slot, byte) in zip(BatterySlot.allCases, bytes) {
                let level = Int(byte & 127)
                state.batteries[slot] = level <= 100 ? .init(percent: level, charging: byte & 128 != 0) : nil
            }
            state.observedQueries.insert(Command.battery)
        }
    }
}

package struct FastPairStatusCodec {
    private var header: [UInt8] = []
    private var body: [UInt8] = []
    private var remaining = 0
    package init() {}

    package mutating func feed(_ bytes: Data) -> [FastPairStatus] {
        var events: [FastPairStatus] = []
        for byte in bytes {
            if header.count < 4 {
                header.append(byte)
                guard header.count == 4 else { continue }
                remaining = Int(header[2]) << 8 | Int(header[3])
            } else {
                if header[2] == 0 && header[3] <= 64 { body.append(byte) }
                remaining -= 1
            }
            guard remaining == 0 else { continue }
            if let event = FastPairStatus(group: header[0], code: header[1], bytes: body) { events.append(event) }
            header.removeAll(keepingCapacity: true)
            body.removeAll(keepingCapacity: true)
        }
        return events
    }
}
