// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
@testable import HeyBudsProtocol

private func baseusBytes(_ text: String) -> Data {
    Data(stride(from: 0, to: text.count, by: 2).map { i in
        UInt8(text.dropFirst(i).prefix(2), radix: 16)!
    })
}

@Test func baseusExactNamesAndEndpoint() throws {
    let catalog = try ModelCatalog()
    #expect(catalog.models.filter { $0.family == .baseus }.count == 4)
    #expect(EarbudFamily.baseus.classicServiceUUIDs.isEmpty)
    #expect(BLEControlProfile.baseus.notify == BaseusProfile.notify)
    #expect(BLEControlProfile.baseus.write == BaseusProfile.write)
    for profile in BaseusProfile.allCases {
        for name in [profile.name] + profile.advertisingNames {
            #expect(BaseusProfile.named(name.uppercased()) == profile)
            #expect(catalog.model(productID:nil,name:name)?.id == profile.modelID)
            #expect(EarbudFamily.baseus.transportKinds(for:name) == ["BLE"])
            #expect(catalog.routingFamily(name:name,services:[.baseus,.oppo]) == nil)
        }
        #expect(catalog.validOverride(profile.modelID,family:.baseus) == nil)
    }
    for name in ["Bowie", "Bass BP1 Pro Max", "BP1", "Test’s Bass BC1", "Other"] {
        #expect(catalog.routingFamily(name:name,services:[.baseus]) == nil)
        #expect(BaseusProfile.named(name) == nil)
    }
}

@Test func baseusCRCAndModelSpecificReports() {
    let ultra = BaseusProfile.ultra
    #expect(ultra.batteryRequest == baseusBytes("789c000a02010102a852"))
    #expect(BaseusProfile.ultraPacket(0x33) == baseusBytes("789c000a020101337c93"))
    #expect(BaseusProfile.ultraPacket(0x34,write:[0,255]) == baseusBytes("789c000c0203033400ffe882"))
    let sample = baseusBytes("789c000e0201050236002a013473")
    #expect(ultra.decode(sample) == .buds(54,42))
    #expect(ultra.decode(baseusBytes("789c000c0201032744016db8")) == .enclosure(68,true))
    #expect(ultra.decode(baseusBytes("789c000e02010533016802059b9e")) == .noise(.anc,anc:104,transparency:2))
    for i in sample.indices {
        var bad = sample
        bad[i] ^= 1
        #expect(ultra.decode(bad) == nil)
    }
    for raw in ["789c000e0201053301580205949e","789c000e0201053303020204ff7e","aa0236002a01"] {
        #expect(ultra.decode(baseusBytes(raw)) == nil)
    }
    for plain in [BaseusProfile.pro,.bc1,.mc1] {
        #expect(plain.decode(sample) == nil)
        #expect(plain.decode(baseusBytes("aa0236002a01")) == .buds(54,42))
        for raw in ["aa0236012a01","aa0265002a01","aa0236002a","aa0236002a0100","aa270102","aa3401","aa330168"] {
            #expect(plain.decode(baseusBytes(raw)) == nil)
        }
    }
    #expect(BaseusProfile.bc1.decode(baseusBytes("aa272001")) == nil)
}

@MainActor private final class BaseusRadio: EarbudTransport {
    let label = "Baseus simulator"
    let serviceUUID: String?
    var onEvent: ((TransportEvent) -> Void)?
    var first: [Data] = []
    var sent: [Data] = []
    var reply: (Data) -> [Data] = { _ in [] }
    init(_ endpoint: String? = BaseusProfile.service) { serviceUUID = endpoint }
    func open() async throws { for packet in first { onEvent?(.data(packet)) } }
    func send(_ bytes: Data) async throws {
        sent.append(bytes)
        for packet in reply(bytes) { onEvent?(.data(packet)) }
    }
    func close() {}
}

@Test @MainActor func baseusProConsumesSubscriptionBatteryWithoutSendingControls() async throws {
    let radio = BaseusRadio()
    radio.first = ["aa0235004901","aa272501","aa3401","aa330168"].map(baseusBytes)
    let session = DeviceSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.ready && session.state.batteries[.left]?.percent == 53)
    #expect(session.state.batteries[.enclosure]?.charging == true)
    #expect(!session.canWrite(Command.setNoise) && session.state.noise == nil)
    radio.onEvent?(.data(baseusBytes("aa0200002201")))
    #expect(session.state.batteries[.left] == nil && session.state.batteries[.right]?.percent == 34)
    await session.refresh()
    #expect(radio.sent.isEmpty)
}

@Test @MainActor func baseusEarClipsReadStatusWithoutANC() async throws {
    for model in [BaseusProfile.bc1, .mc1] {
        let radio = BaseusRadio()
        var game: UInt8 = 0
        radio.reply = { packet in
            switch Array(packet) {
            case [0xBA,2]: return [baseusBytes("aa0234004201")]
            case [0xBA,1]: return [baseusBytes("aa273a00"),baseusBytes("aa330168"),Data([0xAA,0x23,game])]
            case [0xBA,0x24,1]: game=1; return [baseusBytes("aa2401")]
            default: Issue.record("Unexpected command"); return []
            }
        }
        let session = DeviceSession(transport:radio,name:model.name,catalog:try ModelCatalog())
        defer { session.close() }
        try await session.open()
        #expect(session.state.batteries[.enclosure]?.percent == (model == .bc1 ? nil : 58))
        #expect(session.model?.noiseOptions.isEmpty == true && !session.canWrite(Command.setNoise))
        let feature = try #require(session.gameFeature)
        #expect(try await session.setFeature(feature,enabled:true) == .confirmed)
        #expect(radio.sent.last == Data([0xBA,1]))
    }
}

private func baseusUltraReply(_ payload: [UInt8]) -> Data {
    var bytes: [UInt8] = [120,156,0,UInt8(9+payload.count),2,1,UInt8(payload.count)] + payload
    var crc: UInt16 = 65535
    for b in bytes {
        for bit in 0..<8 {
            let feedback = (UInt16(b >> bit) ^ crc) & 1
            crc = (crc >> 1) ^ (feedback * 40961)
        }
    }
    bytes += [UInt8(crc >> 8),UInt8(truncatingIfNeeded:crc)]
    return Data(bytes)
}

@Test @MainActor func baseusUltraKeepsRememberedSelectionsAndRequiresReadback() async throws {
    let radio = BaseusRadio()
    var mode: UInt8 = 0
    var apply = true
    radio.reply = { request in
        switch request[7] {
        case 2: return [baseusUltraReply([2,77,0,45,1])]
        case 0x33: return [baseusUltraReply([0x33,mode,0x66,2,4])]
        case 0x23: return [baseusUltraReply([0x23,0])]
        case 0x34:
            if apply { mode=request[8] }
            return [baseusUltraReply([0x34,1]),baseusUltraReply([0x33,request[8],0x66,2,4])]
        case 0x24: return [baseusUltraReply([0x24,0x0B])]
        default: Issue.record("Unexpected command"); return []
        }
    }
    let session = DeviceSession(transport:radio,name:"BP1 Ultra",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    for target in [NoiseMode.anc,.transparency,.off] {
        #expect(try await session.setNoise(target) == .confirmed)
        #expect(session.state.noise == target)
    }
    let selections = radio.sent.filter { $0[7] == 0x34 }.map { Array($0[8...9]) }
    #expect(selections == [[1,0x66],[2,2],[0,255]])
    apply=false
    do { _ = try await session.setNoise(.anc); Issue.record("ACK or unsolicited report confirmed a stale read") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    #expect(session.state.noise == .off && radio.sent.filter { $0[7] == 0x34 }.count == 4)
    do { _ = try await session.setFeature(FeatureDefinition("game",6),enabled:true); Issue.record("Rejected switch accepted") }
    catch { #expect(error as? ProtocolError == .rejected(11)) }
}

@Test @MainActor func baseusWrongServiceAndWrongEnvelopeCannotAuthorizeWrites() async throws {
    for endpoint in [BaseusProfile.service,"0000FE2C-0000-1000-8000-00805F9B34FB"] {
        let radio = BaseusRadio(endpoint)
        radio.reply = { _ in [baseusBytes("aa0245003801")] }
        let session = BaseusSession(transport:radio,name:"BP1 Ultra",catalog:try ModelCatalog(),timeout:0.05)
        defer { session.close() }
        do { try await session.open();Issue.record("Incorrect endpoint or profile") } catch {}
        #expect(!session.ready && session.model == nil && !session.canWrite(Command.setNoise))
        #expect(radio.sent.count == (endpoint == BaseusProfile.service ? 1 : 0))
    }
}

@Test @MainActor func baseusMissingQueriesKeepOnlyBatteryAndLatePushCannotUnlockControls() async throws {
    let radio = BaseusRadio()
    radio.first = [baseusUltraReply([2,30,0,26,1])]
    let session = BaseusSession(transport:radio,name:"Baseus Bass BP1 Ultra",catalog:try ModelCatalog(),timeout:0.05)
    defer { session.close() }
    try await session.open()
    #expect(session.state.batteries[.left]?.percent == 30)
    radio.onEvent?(.data(baseusUltraReply([0x33,1,2,2,2])))
    radio.onEvent?(.data(baseusUltraReply([0x23,1])))
    #expect(session.model?.noiseOptions.isEmpty == true && session.availableFeatures.isEmpty)
    #expect(!session.canWrite(Command.setNoise) && !session.canWrite(Command.setSwitch))
    #expect(radio.sent.map { $0[7] } == [0x33,0x23])
}

@Test @MainActor func baseusDelayedProPushAndReconnectIsolation() async throws {
    let radio = BaseusRadio()
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.5)
    let task = Task { @MainActor in
        try await Task.sleep(for:.milliseconds(20))
        radio.onEvent?(.data(baseusBytes("aa0230002001")))
    }
    try await session.open()
    try await task.value
    #expect(session.state.batteries[.left]?.percent == 48)
    let old = radio.onEvent
    session.close()
    old?(.data(baseusBytes("aa0235002101")))
    #expect(session.state.batteries.isEmpty && radio.sent.isEmpty)
}
