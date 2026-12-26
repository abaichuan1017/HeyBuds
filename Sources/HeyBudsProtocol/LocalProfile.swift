// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// These are wire formats, not aliases of catalog models. No address, nickname,
/// observed measurement, raw payload or user-supplied command is persisted.
package enum LocalService: String, Codable, CaseIterable, Sendable {
    case opo, opoAlternate, gaia, edifier, maestro, opoBLE, jbl, volume, battery, fastPair

    package var isBLE: Bool { [.opoBLE, .jbl, .volume, .battery].contains(self) }

    package var family: EarbudFamily? {
        switch self {
        case .opo, .opoAlternate, .opoBLE: .oppo
        case .jbl: .jbl
        case .gaia: .vivo
        case .edifier: .edifier
        case .maestro: .google
        case .fastPair, .volume, .battery: nil
        }
    }

    package var uuid: String {
        switch self {
        case .opoAlternate: EarbudFamily.opoAlternate
        case .jbl: JBLProfile.service
        case .volume: "1844"
        case .battery: "180F"
        case .fastPair: NothingProfile.identityService
        default: family?.serviceUUID ?? ""
        }
    }
    package var label: String {
        switch self {
        case .opo: "OPOv1"
        case .opoAlternate: "OPOv1 · 1107"
        case .opoBLE: "OPOv1 BLE"
        case .jbl: "JBL Protocol 3"
        case .volume: "Volume Control"
        case .battery: "Battery Service"
        case .gaia: "vivo GAIA 4"
        case .edifier: "EDIFIER"
        case .maestro: "Maestro"
        case .fastPair: "Fast Pair"
        }
    }

    package var controls: [LocalControl] {
        switch self {
        case .opo, .opoAlternate, .opoBLE: [.listening, .wear, .game, .gameHD, .voice, .dual, .autoAnswer, .longBattery, .spatial, .equalizer]
        case .gaia: [.listening, .wear, .game, .spatial, .equalizer]
        case .edifier, .jbl: [.listening]
        case .maestro: [.listening, .equalizer]
        case .volume: [.mute]
        case .battery, .fastPair: []
        }
    }

    package func accepts(_ key: LocalControl, _ value: LocalValue) -> Bool {
        guard controls.contains(key) else { return false }
        switch (key, value) {
        case (.listening, .mode(let mode)):
            if family == .oppo { return Self.opoNoise[mode] != nil }
            return [.off, .anc, .transparency].contains(mode)
        case (.equalizer, .preset(let n)):
            switch self {
            case .maestro: return Int(n) < GoogleMaestro.presets.count
            case .gaia: return n < 6
            default: return n < 0x60
            }
        case (.spatial, .scene(let n)): return n <= 2
        case (_, .flag): return key.feature != nil
        default: return false
        }
    }

    // OPOv1 report masks and write masks differ. Only support the documented
    // multi-level layout. Never reinterpret a reported bit as a SET payload.
    package static let opoNoise: [NoiseMode: (report: UInt16, write: [UInt8])] = [
        .off: (8, [1]), .transparency: (0x100, [4]), .deep: (16, [16]),
        .medium: (32, [32]), .light: (64, [64]), .smart: (128, [128]), .adaptive: (0x800, [0,8])
    ]
}

package enum LocalValue: Equatable, Hashable, Codable, Sendable {
    case mode(NoiseMode), flag(Bool), preset(UInt8), scene(UInt8)
}

package enum LocalControl: String, Codable, CaseIterable, Sendable, Identifiable {
    case listening, wear, game, gameHD, voice, dual, autoAnswer, longBattery, spatial, equalizer, mute
    package var id: String { rawValue }
    package var feature: FeatureDefinition? {
        switch self {
        case .wear: .init("wear", 4)
        case .game: .init("game", 6)
        case .gameHD: .init("game", 0x28)
        case .voice: .init("voice", 9)
        case .dual: .init("dual", 0x11)
        case .autoAnswer: .init("autoAnswer", 0x12)
        case .longBattery: .init("longBattery", 0x17)
        case .mute: .init("outputMute", 0xF1) // UI identity only. VCS has its own control point.
        default: nil
        }
    }
    package var query: UInt16 {
        switch self {
        case .listening: Command.noise
        case .equalizer: Command.equalizer
        case .spatial: Command.spatial
        default: Command.switches
        }
    }
    package var write: UInt16 {
        switch self {
        case .listening: Command.setNoise
        case .equalizer: Command.setEQ
        case .spatial: Command.setSpatial
        default: Command.setSwitch
        }
    }
    package func value(in state: DeviceState) -> LocalValue? {
        switch self {
        case .listening: return state.noise.map(LocalValue.mode)
        case .equalizer: return state.eq.map(LocalValue.preset)
        case .spatial: return state.spatial.map(LocalValue.scene)
        default: return feature.flatMap { state.switches[$0.switchID] }.map(LocalValue.flag)
        }
    }
}

package struct LocalProfile: Equatable, Codable, Sendable {
    package let service: LocalService
    package let signature: String
    package let peer: String?
    package var verified: [LocalControl: Set<LocalValue>]
    package init(service: LocalService, signature: String, peer: String? = nil, verified: [LocalControl: Set<LocalValue>] = [:]) {
        self.service = service
        self.signature = signature
        self.peer = peer
        self.verified = verified
    }

    private enum CodingKeys: String, CodingKey { case service, signature, peer, verified }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(service: try values.decode(LocalService.self, forKey: .service),
                  signature: try values.decode(String.self, forKey: .signature),
                  peer: try values.decodeIfPresent(String.self, forKey: .peer),
                  verified: try values.decode([LocalControl: Set<LocalValue>].self, forKey: .verified))
        // Early profiles could contain two strengths of ANC without ever
        // crossing a mode boundary. Retain unrelated completed checks.
        if let modes = verified[.listening], modes.count >= 2,
           modes.allSatisfy({ service.accepts(.listening, $0) }), !hasDistinctModes {
            verified.removeValue(forKey: .listening)
        }
    }

    private var hasDistinctModes: Bool {
        guard let modes = verified[.listening] else { return true }
        return Set(modes.compactMap { value -> NoiseMode? in
            guard case .mode(let mode) = value else { return nil }
            return mode.group
        }).count >= 2
    }

    package var valid: Bool {
        hasDistinctModes &&
        Data(base64Encoded: signature)?.count == 32 && (service.isBLE ? peer.flatMap { Data(base64Encoded: $0) }?.count == 32 : peer == nil) &&
        !(verified[.game] != nil && verified[.gameHD] != nil) &&
        verified.allSatisfy { key, values in
            values.count >= 2 && values.allSatisfy { service.accepts(key, $0) }
        }
    }

    /// Silent updates may only add verified choices on the same physical route.
    package func includes(_ previous: LocalProfile) -> Bool {
        service == previous.service && signature == previous.signature && peer == previous.peer &&
        previous.verified.allSatisfy { key, values in verified[key]?.isSuperset(of: values) == true }
    }

    package func model(active: Set<LocalControl>) -> DeviceModel {
        let noise = NoiseMode.allCases.filter { active.contains(.listening) && verified[.listening]?.contains(.mode($0)) == true }
        let presets = (verified[.equalizer] ?? []).compactMap { value -> UInt8? in
            if active.contains(.equalizer), case let .preset(id) = value { return id }
            return nil
        }.sorted()
        let spatial = (verified[.spatial] ?? []).compactMap { value -> UInt8? in
            if active.contains(.spatial), case let .scene(id) = value { return id }
            return nil
        }.sorted()
        let function: JSONValue = .object([
            "singleBattery": .bool([.edifier, .volume, .battery, .jbl].contains(service)),
            "spatialTypes": .array(spatial.map { .number(Double($0)) })
        ])
        return DeviceModel(raw: .object(["protocolFamily": .string((service.family ?? .google).rawValue),
                                         "function": function, "localProfile": .bool(true)]),
                           id: "local." + service.rawValue, name: service.label, brand: service.label, aliases: [],
                           noiseOptions: noise.map { NoiseOption(mode: $0, writeBytes: []) },
                           presets: presets.map { EQPreset(id: $0, chinese: "预设 \($0)", english: "Preset \($0)", minimumFirmware: nil) })
    }
}

extension DeviceModel {
    /// Internal decoder context only. The UI receives a separate projection
    /// limited to the settings that passed both halves of a round trip.
    package static func localDecoder(_ service: LocalService) -> DeviceModel {
        let gaia = service == .gaia
        let functions: JSONValue = .object([
            "singleBattery": .bool(!gaia), "wearDetection": .bool(gaia), "gameMode": .bool(gaia),
            "spatialTypes": .array(gaia ? [.number(0), .number(1), .number(2)] : [])
        ])
        let raw: JSONValue = .object([
            "protocolFamily": .string(gaia ? "vivo" : "edifier"), "function": functions,
            "gaiaVersion": .number(4), "noiseSuffix": .array([.number(3), .number(1)])
        ])
        return DeviceModel(raw: raw, id: "decoder." + service.rawValue, name: service.label, brand: service.label,
                           aliases: [], noiseOptions: [.init(mode: .off, writeBytes: [1]),
                            .init(mode: .anc, writeBytes: [gaia ? 0 : 2]),
                            .init(mode: .transparency, writeBytes: [gaia ? 2 : 3])],
                           presets: gaia ? (UInt8(0)...5).map { EQPreset(id: $0, chinese: "", english: "", minimumFirmware: nil) } : [])
    }
}
