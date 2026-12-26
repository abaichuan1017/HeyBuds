// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Ceramics MK2 uses an independent RX counter. Records are length-tagged.
// A terminator inside an item (including its value) never ends a frame.
package struct RoseReport: Equatable {
    package enum Field: UInt8, CaseIterable {
        case firmware = 0x0D, battery = 0x0C, noise = 0x09, level = 0x2C, preset = 0x2A, game = 0x0E
    }
    package let sequence: UInt8
    package let values: [Field: [UInt8]]
    package let acknowledgement: Bool

    package var hasIdentityReading: Bool {
        values[.firmware] != nil || values[.battery]?.contains(where: { (1...100).contains($0) }) == true
    }
    package static let strengths: [UInt8: NoiseMode] = [1: .light, 3: .medium, 5: .deep]
    package static let modes: [UInt8: NoiseMode] = [1: .anc, 2: .off, 3: .transparency, 4: .wind]

    package func merge(into state: inout DeviceState, level: inout NoiseMode?) {
        if let version = values[.firmware] {
            state.firmware = version.map(String.init).joined(separator: version.allSatisfy { $0 < 10 } ? "" : ".")
            state.observedQueries.insert(Command.firmware)
        }
        if let percents = values[.battery] {
            for (slot, percent) in zip([BatterySlot.left, .right, .enclosure], percents) {
                state.batteries[slot] = (1...100).contains(percent) ? BatteryReading(percent: Int(percent)) : nil
            }
            if !state.batteries.isEmpty { state.observedQueries.insert(Command.battery) }
        }
        if let strength = values[.level]?.first {
            level = Self.strengths[strength]
            if state.noise?.group == .anc && state.noise != .wind { state.noise = level ?? .anc }
        }
        if let raw = values[.noise]?.first, let mode = Self.modes[raw] {
            state.noise = mode == .anc ? level ?? .anc : mode
            state.observedQueries.insert(Command.noise)
        }
        if let eq = values[.preset]?.first {
            state.eq = eq
            state.observedQueries.insert(Command.equalizer)
        }
        if let game = values[.game]?.first {
            state.switches[6] = game == 1
            state.observedQueries.insert(Command.switches)
        }
    }
}

package struct RoseCodec {
    package typealias Field = RoseReport.Field
    private var pending: [UInt8] = []
    private var next: UInt8 = 0
    package init() {}

    private mutating func packet(_ body: [UInt8]) -> Data {
        var frame: [UInt8] = [0xFF, next, UInt8(body.count)] + body
        next &+= 1
        frame.append(frame.reduce(0, &+))
        frame.append(0xAA)
        return Data(frame)
    }
    package mutating func query(_ fields: [Field] = Field.allCases) -> Data {
        packet([0xFA] + fields.map(\.rawValue))
    }
    package mutating func set(_ field: Field, to byte: UInt8) throws -> Data {
        guard field != .battery, field != .firmware, Self.valid(field, [byte]) else { throw ProtocolError.unsupported }
        return packet([field.rawValue, byte])
    }
    private static func valid(_ field: Field, _ bytes: [UInt8]) -> Bool {
        switch field {
        case .firmware: return bytes.count == 3 && !bytes.allSatisfy { $0 == 0xFF }
        case .battery: return bytes.count == 3
        case .game: return bytes.count == 1 && bytes[0] <= 1
        case .preset: return bytes.count == 1 && bytes[0] <= 2
        case .noise: return bytes.count == 1 && RoseReport.modes[bytes[0]] != nil
        case .level: return bytes.count == 1 && RoseReport.strengths[bytes[0]] != nil
        }
    }
    package mutating func feed(_ data: Data) -> [RoseReport] {
        pending.append(contentsOf: data)
        var results: [RoseReport] = []
        var cursor = 0
        scan: while cursor < pending.count {
            guard pending[cursor] == 0xDD else { cursor += 1; continue }
            var item = cursor + 2
            var fields: [Field: [UInt8]] = [:]
            var ack = false
            var seen = Set<UInt8>()
            while item < pending.count {
                let length = Int(pending[item])
                let end = item + 1 + length
                guard (1...64).contains(length), end + 2 - cursor <= 256 else { cursor += 1; continue scan }
                guard end + 2 <= pending.count else { break scan }
                let key = pending[item+1]
                guard seen.insert(key).inserted else { cursor += 1; continue scan }
                if key == 0xFE && length == 1 { ack = true }
                if let field = Field(rawValue: key) {
                    let bytes = Array(pending[(item+2)..<end])
                    if Self.valid(field, bytes) { fields[field] = bytes }
                }
                if pending[end+1] == 0xAA {
                    guard pending[cursor..<end].reduce(0, &+) == pending[end] else { cursor += 1; continue scan }
                    if !fields.isEmpty || ack {
                        results.append(RoseReport(sequence: pending[cursor+1], values: fields, acknowledgement: ack))
                    }
                    cursor = end + 2
                    continue scan
                }
                item = end
            }
            break
        }
        if cursor > 0 { pending.removeFirst(cursor) }
        return results
    }
}
