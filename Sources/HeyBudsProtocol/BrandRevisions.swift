// Independent wire implementation. Protocol evidence: OpenFreebuds #149/#153/#167,
// EncoDeck 93637fd0 (including #18/#20/#30), FxRayHughes/vivopods-mac.
import Foundation

extension JSONValue {
    func withBrandRevision(_ update: JSONValue) -> JSONValue {
        guard case .object(var entry) = self, case .object(let changes) = update else { return self }
        for (key, value) in changes {
            if case .object(var flags) = entry[key], case .object(let additions) = value {
                flags.merge(additions) { _, revised in revised }
                entry[key] = .object(flags)
            } else {
                entry[key] = value
            }
        }
        return .object(entry)
    }
}

extension DeviceModel {
    package var isWingcloud: Bool { id == "honor:choice-x5s-pro" }
    package var isX10Pro: Bool { id == "honor:earbuds-x10-pro" }
    package var isFreePro: Bool { id == "edifier:182" }
    package var isW830: Bool { id == "edifier:W830NB" }
    package var dualQuery: UInt16 { isX10Pro ? 0x2B2E : 0x2B2F }
    package var dualWrite: UInt16 { isX10Pro ? 0x2B2F : 0x2B2E }
}

package enum Wingcloud {
    static func fields(_ bytes: [UInt8]) -> [UInt8:[UInt8]]? {
        var input = bytes[...], result = [UInt8:[UInt8]]()
        while !input.isEmpty {
            guard let tag = input.popFirst(), let length = input.popFirst(), result[tag] == nil, tag != 127 else { return nil }
            var size = Int(length)
            if length >= 128 {
                guard let low = input.popFirst() else { return nil }
                size = Int(length & 127) * 256 + Int(low)
            }
            guard size <= input.count else { return nil }
            result[tag] = Array(input.prefix(size))
            input = input.dropFirst(size)
        }
        return result
    }

}

extension BrandFrameCodec {
    package static func vivoPacket(_ frame: BrandFrame) -> Data {
        let vendor: UInt8 = frame.command & 0x7FFF == 0x0300 ? 10 : 27
        return Data([0,vendor,UInt8(frame.command >> 8),UInt8(truncatingIfNeeded: frame.command)] + frame.payload)
    }
    package static func vivoNotification(_ packet: Data) -> [BrandFrame] {
        let b = Array(packet)
        guard (4...512).contains(b.count), b[0] == 0 else { return [] }
        let command = UInt16(b[2]) << 8 | UInt16(b[3])
        guard command == 0x8300 ? b[1] == 10 : b[1] == 27 && [0x8207,0x8230,0x8249].contains(command) else { return [] }
        return [BrandFrame(command,Array(b.dropFirst(4)))]
    }
}

package struct W830Codec {
    private var pending = [UInt8]()
    package init() {}
    package static func encode(_ frame: BrandFrame) throws -> Data {
        guard let command = UInt8(exactly:frame.command), frame.payload.count <= 4096 else { throw ProtocolError.invalidPayload }
        let length = frame.payload.count
        var wire: [UInt8] = [0xAA,0xEC,command,UInt8(length >> 8),UInt8(truncatingIfNeeded:length)]
        wire += frame.payload.map { $0 ^ 0xA5 }
        wire.append(wire.reduce(0,&+))
        return Data(wire)
    }
    package mutating func feed(_ data: Data) -> [BrandFrame] {
        pending += data
        var frames = [BrandFrame]()
        while pending.count >= 5 {
            let size = Int(pending[3]) * 256 + Int(pending[4])
            guard (pending[0] == 0xBB || pending[0] == 0xCC), pending[1] == 0xEC, size <= 4096 else {
                pending.removeFirst(); continue
            }
            guard pending.count >= size + 6 else { break }
            guard pending.prefix(5 + size).reduce(UInt8(0),&+) == pending[5 + size] else {
                pending.removeFirst(); continue
            }
            frames.append(BrandFrame(UInt16(pending[2]),pending[5..<(5+size)].map { $0 ^ 0xA5 }))
            pending.removeFirst(6+size)
        }
        return frames
    }
}

extension BrandState {
    static func edifier(_ frame: BrandFrame, model: DeviceModel, state: inout DeviceState) -> UInt16? {
        let p = frame.payload
        guard let first = p.first else { return nil }
        switch frame.command {
        case 0xD0:
            guard first <= 100, !model.isFreePro || (p.count == 1 && first > 0) else { return nil }
            state.batteries[.left] = BatteryReading(percent:Int(first))
            return Command.battery
        case 0xCC where !model.noiseOptions.isEmpty:
            if model.isW830 {
                guard first == 27, p.count >= 2, (1...6).contains(p[1]),
                      p.count == 2 || (p.count == 3 && p[1] == 5 && (3...9).contains(p[2])) else { return nil }
                state.edifierSlot = p[1]
                state.noise = [1:.anc,2:.anc,3:.anc,4:.anc,5:.transparency,6:.off][p[1]]
                state.edifierAmbient = p.count == 3 ? Int(p[2])-6 : nil
            } else {
                guard let mode = model.noiseOptions.first(where:{ $0.writeBytes == [first] })?.mode,
                      !model.isFreePro || p == [first,6] else { return nil }
                state.noise = mode
                if model.id == "edifier:W820NB" {
                    state.edifierAmbient = p.count == 2 && (3...9).contains(p[1]) ? Int(p[1])-6 : nil
                }
            }
            return Command.noise
        case 0xD5 where p.count == 1 && model.presets.contains(where:{ $0.id == first }):
            state.eq = first
            return Command.equalizer
        case 8 where model.supportsGame && p.count == 1 && first <= 1:
            state.switches[6] = first == 1
            return Command.switches
        case 8 where model.isW830 && p.count == 2 && first <= 2:
            state.spatial = first
            state.edifierSceneExtra = p[1]
            return Command.spatial
        default: return nil
        }
    }
}
