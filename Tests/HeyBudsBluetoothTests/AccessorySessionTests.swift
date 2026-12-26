// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
@testable import HeyBudsProtocol

@MainActor final class AccessorySimulator: EarbudTransport {
    let label = "Simulated accessory"
    let serviceUUID: String?
    var onEvent: ((TransportEvent) -> Void)?
    var sent: [[UInt8]] = []
    var reply: ([UInt8]) throws -> [Data] = { _ in [] }
    var connected = false
    init(_ service: String?) { serviceUUID = service }
    func open() async throws { connected = true }
    func close() { connected = false }
    func send(_ bytes: Data) async throws {
        guard connected else { throw ProtocolError.disconnected }
        let packet = Array(bytes)
        sent.append(packet)
        for frame in try reply(packet) { onEvent?(.data(frame)) }
    }
}

private func roseReply(_ sequence: UInt8, _ fields: [[UInt8]]) -> Data {
    var bytes: [UInt8] = [0xDD, sequence]
    for field in fields { bytes.append(UInt8(field.count)); bytes += field }
    bytes.append(bytes.reduce(0, &+))
    return Data(bytes + [0xAA])
}

@Test func roseBoundedFramingValidatesEachFieldAndRecovers() throws {
    var decoder = RoseCodec()
    #expect(Array(decoder.query()) == [255, 0, 7, 250, 13, 12, 9, 44, 42, 14, 134, 170])
    let input = roseReply(24, [[13, 1, 6, 0], [12, 48, 0, 99], [9, 1], [44, 3], [42, 2], [14, 0], [88, 0xDD, 0xAA]])
    var bad = input
    bad[bad.count-2] ^= 1
    var recovered: [RoseReport] = []
    for byte in Data([0xDD, 1, 0xFF]) + bad + input { recovered += decoder.feed(Data([byte])) }
    let item = try #require(recovered.first)
    #expect(recovered.count == 1 && item.hasIdentityReading)
    var state = DeviceState()
    var level: NoiseMode?
    item.merge(into: &state, level: &level)
    #expect(state.noise == .medium && state.eq == 2 && state.switches[6] == false)
    #expect(state.batteries[.left]?.percent == 48 && state.batteries[.right] == nil && state.batteries[.enclosure]?.percent == 99)
    #expect(state.firmware == "160")
    #expect(decoder.feed(roseReply(0, [[9, 4], [9, 2]])).isEmpty)
    #expect(decoder.feed(roseReply(1, [[14, 2], [9, 9], [42, 3], [12, 1, 1]])).isEmpty)
    #expect(throws: ProtocolError.unsupported) { try decoder.set(.battery, to: 1) }
    #expect(throws: ProtocolError.unsupported) { try decoder.set(.level, to: 2) }
}

@Test func roseAndSoundcoreRequireIndependentModelEvidence() throws {
    let catalog = try ModelCatalog()
    let uuid = try #require(EarbudFamily.rose.serviceUUID)
    var raw = try #require(UUID(uuidString: uuid)).uuid
    #expect(SoundcoreProfile.isVendorService(withUnsafeBytes(of: &raw) { Data($0) }))
    for name in ["ROSE Ceramics MK2", "弱水时砂 Ceramics MK2", "Rose Technics Ceramics MK2"] {
        #expect(catalog.routingFamily(name: name, services: [.rose]) == .rose)
        #expect(catalog.routingFamily(name: name, services: [.rose, .oppo]) == nil)
    }
    for name in ["Renamed audio", "FreeBuds 7", "Ceramics MK2", "ROSE Ceramics MK2 X"] {
        let match = Discovery.candidate(name: name, address: "mock", connected: true, catalog: catalog,
            advertised: [.rose: [uuid]], samsungID: .absent, isAudio: true, includingSystemAudio: true)
        #expect(match?.systemAudioOnly == true && match?.localServices.isEmpty == true)
    }
    #expect(catalog.routingFamily(name: "Soundcore Life Q30", services: [.rose]) == .soundcore)
    #expect(catalog.routingFamily(name: "EarFun Air Pro 4", services: []) == nil)
}

@Test @MainActor func roseWritesNeedFreshValuesAndDoNotOfferMultipoint() async throws {
    let sim = AccessorySimulator(EarbudFamily.rose.serviceUUID)
    var snapshot: [UInt8: [UInt8]] = [13: [1, 6, 0], 12: [83, 46, 57], 9: [2], 44: [3], 42: [2], 14: [0]]
    var counter: UInt8 = 41
    var ackOnly = false
    sim.reply = { bytes in
        counter &+= 1
        if bytes[3] != 0xFA {
            snapshot[bytes[3]] = [bytes[4]]
            return [roseReply(counter, [[254]])]
        }
        if ackOnly { return [roseReply(counter, [[254]])] }
        return [roseReply(counter, bytes[4..<(bytes.count-2)].compactMap { id in snapshot[id].map { [id] + $0 } })]
    }
    let controller = RoseSession(transport: sim, name: "ROSE Ceramics MK2", catalog: try ModelCatalog(), timeout: 0.08)
    defer { controller.close() }
    try await controller.open()
    #expect(controller.availableFeatures == [FeatureDefinition("game", 6)])
    #expect(try await controller.setNoise(.deep) == .confirmed)
    #expect(controller.state.noise == .deep && sim.sent.count == 5)
    #expect(try await controller.setNoise(.wind) == .confirmed)
    #expect(try await controller.setEQ(0) == .confirmed)
    #expect(try await controller.setFeature(.init("game", 6), enabled: true) == .confirmed)
    await #expect(throws: ProtocolError.unsupported) { try await controller.setFeature(.init("dual", 17), enabled: true) }
    ackOnly = true
    await #expect(throws: ProtocolError.timeout(0)) { try await controller.setNoise(.off) }
    #expect(!controller.ready)
}

private func earFunReply(_ query: UInt8, _ value: [UInt8], status: UInt8 = 0) -> Data {
    Data([255, 3, 0, UInt8(value.count + 1), 0, 10, 0x83, query, status] + value)
}

@Test @MainActor func earFunAirPro4PlusChecksFirmwareAndReadsBackWithoutRestarting() async throws {
    let sim = AccessorySimulator(EarbudFamily.earfun.serviceUUID)
    var version = "Different"
    var readings: [UInt8: UInt8] = [6: 31, 7: 67, 23: 0, 0x15: 2, 0x13: 0, 0x26: 1]
    sim.reply = { packet in
        guard packet.prefix(7).elementsEqual([255, 4, 0, UInt8(packet.count-8), 0, 10, 3]) else { throw ProtocolError.invalidPayload }
        let key = packet[7]
        if key == 9 {
            let reply = earFunReply(key, Array(version.utf8))
            return [reply.prefix(4), reply.dropFirst(4)]
        }
        if packet.count == 9 { readings[key+1] = packet[8]; return [earFunReply(key, [])] }
        return [earFunReply(key, [try #require(readings[key])])]
    }
    let catalog = try ModelCatalog()
    let other = EarFunSession(transport: sim, name: "EarFun Air Pro 4+", catalog: catalog, timeout: 0.1)
    await #expect(throws: ProtocolError.unsupported) { try await other.open() }
    #expect(sim.sent.count == 1 && !sim.connected)
    version = "TW700_20261201_v1.3.7"
    let session = DeviceSession(transport: sim, name: "EarFun Air Pro 4+", catalog: catalog)
    defer { session.close() }
    try await session.open()
    #expect(session.state.noise == .transparency && session.state.batteries[.left]?.percent == 31)
    #expect(session.state.batteries[.enclosure] == nil && session.state.switches[17] == true)
    #expect(!session.canSetFeature(.init("dual",17)))
    await #expect(throws: ProtocolError.unsupported) { try await session.setFeature(.init("dual", 17), enabled: false) }
    #expect(try await session.setNoise(.anc) == .confirmed)
    #expect(try await session.setFeature(.init("game", 6), enabled: true) == .confirmed)
    #expect(!sim.sent.contains { $0[7] == 8 || $0[7] == 0x27 })
}

@Test @MainActor func roseRejectsOldOrContradictedReadbacksAcrossCounterWrap() async throws {
    let sim = AccessorySimulator(EarbudFamily.rose.serviceUUID)
    var reads = 0
    sim.reply = { packet in
        guard packet[3] == 0xFA else { return [] }
        reads += 1
        switch reads {
        case 1: return [roseReply(254, [[13, 1, 6, 0], [42, 0]])]
        case 2:
            // Sequence 254 is a replay. The 0 wrap is followed by an
            // immediate contradictory push in the same transport callback.
            return [roseReply(254, [[42, 0]]) + roseReply(0, [[42, 0]]) + roseReply(1, [[42, 2]])]
        default: return [roseReply(2, [[42, 0]])]
        }
    }
    let session = RoseSession(transport: sim, name: "ROSE Ceramics MK2", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    sim.onEvent?(.data(roseReply(255, [[42, 2]])))
    sim.onEvent?(.data(roseReply(254, [[42, 0]])))
    #expect(session.state.eq == 2)
    #expect(try await session.setEQ(0) == .confirmed)
    #expect(reads == 3 && session.state.eq == 0)
    #expect(sim.sent.filter { $0[3] == 42 }.count == 1)
}

@Test @MainActor func roseReturningToANCPreservesTheReportedLevel() async throws {
    let sim = AccessorySimulator(EarbudFamily.rose.serviceUUID)
    sim.reply = { packet in
        if packet[3] != 0xFA { return [] }
        if packet.count > 9 { return [roseReply(1, [[13, 1, 6, 0], [9, 2], [44, 3]])] }
        return [roseReply(2, [[9, 1], [44, 3]])]
    }
    let session = RoseSession(transport: sim, name: "ROSE Ceramics MK2", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    let target = try #require(session.model?.noiseOptions.first { $0.mode.group == .anc }?.mode)
    #expect(target == .medium)
    #expect(try await session.setNoise(target) == .confirmed)
    #expect(session.state.noise == .medium)
    #expect(sim.sent.filter { $0[3] == 44 }.isEmpty)
}
