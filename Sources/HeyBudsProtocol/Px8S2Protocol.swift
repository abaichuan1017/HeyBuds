// Wire reference: herenickname/HeadBridge 8b38a1df, docs/BowersWilkinsRPC.md
// and its explicit Px8 S2 profile. This subset deliberately excludes Px8.
import Foundation

public enum Px8S2Protocol {
    public static let modelID = "bowerswilkins:px8-s2"
    public static let requestUUID = "ADA50CE9-67B8-4A97-9D8E-37E1D083156C"
    public static let responseUUID = "CB909093-3559-4B0C-9A7F-3F1773122FDC"

    public static func matches(_ name: String) -> Bool {
        ["px8s2", "bowerswilkinspx8s2"].contains(EarbudFamily.normalize(name))
    }

    public enum Command: UInt16, Sendable {
        case battery = 0x080C, charging = 0x080B, noise = 0x0301, setNoise = 0x0302
    }

    public static func get(_ key: Command) throws -> Data {
        guard key != .setNoise else { throw ProtocolError.unsupported }
        return Data([4, 0x0B, 0x12, UInt8(truncatingIfNeeded: key.rawValue), UInt8(key.rawValue >> 8)])
    }

    // Standard zero-based profile. The original Px8 is one-based.
    private static let modes: [NoiseMode] = [.off, .anc, .transparency]
    public static func set(_ mode: NoiseMode) throws -> Data {
        guard let value = modes.firstIndex(of: mode) else { throw ProtocolError.unsupported }
        return Data([7, 0x0B, 0x92, 2, 3, 1, 0, UInt8(value)])
    }

    public static func permittedRequest(_ data: Data) -> Bool {
        if [Command.battery, .charging, .noise].contains(where: { (try? get($0)) == data }) { return true }
        return modes.contains { (try? set($0)) == data }
    }

    public struct Reply: Sendable, Equatable {
        public let command: Command
        public let error: UInt16
        public let payload: [UInt8]

        // Only scalar positive MessagePack integers are meaningful here.
        public var number: UInt8? {
            guard error == 0, let marker = payload.first else { return nil }
            if marker <= 0x7F && payload.count == 1 { return marker }
            let lengths: [UInt8:Int] = [0xCC:1, 0xCD:2, 0xCE:4, 0xCF:8, 0xD0:1, 0xD1:2, 0xD2:4, 0xD3:8]
            guard let n = lengths[marker], payload.count == n+1, payload.last! <= 127,
                  payload.dropFirst().dropLast().allSatisfy({ $0 == 0 }) else { return nil }
            return payload.last
        }
        public var mode: NoiseMode? {
            guard command == .noise, let n = number, Int(n) < modes.count else { return nil }
            return modes[Int(n)]
        }
        public var percent: Int? {
            guard command == .battery, let n = number, n <= 100 else { return nil }
            return Int(n)
        }
        public var charging: Bool? {
            guard command == .charging, error == 0 else { return nil }
            return payload == [0xC3] ? true : payload == [0xC2] ? false : nil
        }
    }

    // One ATT value per RPC. Do not accept 0D pushes as a solicited GET.
    public static func reply(_ data: Data) -> Reply? {
        guard (5...17).contains(data.count) else { return nil }
        let p = Array(data)
        guard p[0] == 0x0C, let key = Command(rawValue: UInt16(p[3]) << 8 | UInt16(p[2])) else { return nil }
        let error = UInt16(p[4]) | (p.count > 5 ? UInt16(p[5]) << 8 : 0)
        if p[1] == 0x12, p.count == 5 || p.count == 6 {
            return Reply(command:key, error:error, payload:[])
        }
        guard p[1] == 0x92, p.count >= 9, p[7] == 0, Int(p[6]) == p.count-8 else { return nil }
        return Reply(command:key, error:error, payload:Array(p.dropFirst(8)))
    }
}
