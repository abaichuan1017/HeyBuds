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
    var onSubscribe: (() -> Void)?
    var sent: [Data] = []
    var reply: (Data) -> [Data] = { _ in [] }
    init(_ endpoint: String? = BaseusProfile.service) { serviceUUID = endpoint }
    func open() async throws {
        for packet in first { onEvent?(.data(packet)) }
        onSubscribe?()
    }
    func send(_ bytes: Data) async throws {
        sent.append(bytes)
        for packet in reply(bytes) { onEvent?(.data(packet)) }
    }
    func close() {}
}

@Test @MainActor func baseusProConsumesSubscriptionBatteryWithoutSendingControls() async throws {
    let radio = BaseusRadio()
    radio.first = ["aa0235004901","aa272501","aa3401","aa330168"].map(baseusBytes)
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.06)
    defer { session.close() }
    try await session.open()
    #expect(session.ready && session.state.batteries[.left]?.percent == 53)
    #expect(session.state.batteries[.enclosure]?.charging == true)
    #expect(!session.canWrite(Command.setNoise) && session.state.noise == nil)
    radio.onEvent?(.data(baseusBytes("aa0200002201")))
    #expect(session.state.batteries[.left] == nil && session.state.batteries[.right]?.percent == 34)
    await session.refresh()
    #expect(radio.sent == [baseusBytes("ba42")])
    #expect(session.ready && session.model?.presets.isEmpty == true)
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
    let catalog = try ModelCatalog()
    // Deliver to the subscriber that opened this link, even if the radio is
    // later reused. A busy main actor can outlast a 90 ms test-only deadline.
    var delivery: Task<Void, Error>?
    radio.onSubscribe = { [weak radio] in
        let notify = radio?.onEvent
        delivery = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(20))
            notify?(.data(baseusBytes("aa0230002001")))
        }
    }
    radio.reply = { $0 == baseusBytes("ba42") ? [baseusBytes("aa4201")] : [] }
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:catalog)
    defer { delivery?.cancel(); session.close() }
    try await session.open()
    try await delivery?.value
    #expect(session.ready && session.state.batteries[.left]?.percent == 48 && session.state.eq == 1)
    let old = try #require(radio.onEvent)
    session.close()
    old(.data(baseusBytes("aa0235002101")))
    #expect(session.state.batteries.isEmpty && radio.sent == [baseusBytes("ba42")])

    // A stale callback cannot supply the battery needed by a new subscription.
    radio.onSubscribe = { old(.data(baseusBytes("aa0235002101"))) }
    let next = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:catalog,timeout:0.09)
    defer { next.close() }
    await #expect(throws:ProtocolError.timeout(Command.battery)) { try await next.open() }
    #expect(!next.ready && next.state.batteries.isEmpty && radio.sent == [baseusBytes("ba42")])
}

@Test func baseusProPresetReportsAreModelBoundAndNeverUseEcho() throws {
    let catalog = try ModelCatalog()
    for profile in BaseusProfile.allCases {
        let pro = profile == .pro
        #expect(catalog.model(id: profile.modelID)?.presets.map(\.id) == (pro ? [0,1,2] : []))
        for slot: UInt8 in 0...2 {
            #expect(profile.decode(Data([0xAA,0x42,slot])) == (pro ? .preset(slot) : nil))
            #expect(profile.decode(Data([0xAA,0x43,slot])) == nil)
        }
        for bytes in ["aa4203","aa42","aa420c00","aa420100","ba4201","aa430c01","aa430c"] {
            #expect(profile.decode(baseusBytes(bytes)) == nil)
        }
        #expect(profile.decode(baseusBytes("aa430c00")) == (pro ? .rejected(0x43) : nil))
    }
}

@Test @MainActor func baseusProReadsAllThreePresetsAndNeverWritesANC() async throws {
    let radio = BaseusRadio()
    radio.first = [baseusBytes("aa0233005a01")]
    var preset: UInt8 = 0
    radio.reply = { packet in
        if packet == baseusBytes("ba42") { return [Data([0xAA,0x42,preset])] }
        guard packet.starts(with:[0xBA,0x43]), packet.count == 3 else {
            Issue.record("Unexpected Baseus Pro command")
            return []
        }
        preset = packet[2]
        return [Data([0xAA,0x43,preset])]
    }
    let session = DeviceSession(transport:radio,name:"Baseus Bass BP1 Pro ANC",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.state.eq == 0 && session.canWrite(Command.setEQ,reading:Command.equalizer))
    #expect(session.model?.noiseOptions.isEmpty == true && session.gameFeature == nil)
    for slot: UInt8 in [1,2,0] {
        #expect(try await session.setEQ(slot) == .confirmed)
        #expect(session.state.eq == slot)
        #expect(Array(radio.sent.suffix(3)) == [Data([0xBA,0x43,slot]),baseusBytes("ba42"),baseusBytes("ba42")])
    }
    await #expect(throws:ProtocolError.unsupported) { try await session.setEQ(3) }
    await #expect(throws:ProtocolError.unsupported) { try await session.setNoise(.anc) }
    #expect(radio.sent.count == 10)
}

@Test @MainActor func baseusProRejectionOrSilenceCannotConfirmOrLoseBattery() async throws {
    for rejected in [true,false] {
        let radio = BaseusRadio()
        radio.first = [baseusBytes("aa0235004901")]
        var changed = false
        radio.reply = { packet in
            if packet == baseusBytes("ba4301") {
                changed = true
                return [baseusBytes(rejected ? "aa430c00" : "aa4301")]
            }
            return [baseusBytes(changed ? "aa4301" : "aa4200")]
        }
        let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.06)
        defer { session.close() }
        try await session.open()
        let expected: ProtocolError = rejected ? .rejected(12) : .timeout(Command.equalizer)
        await #expect(throws:expected) { try await session.setEQ(1) }
        #expect(session.ready && session.state.batteries[.left]?.percent == 53)
        #expect(radio.sent.filter { $0 == baseusBytes("ba4301") }.count == 1)
        if rejected {
            #expect(session.state.eq == 0)
        } else {
            radio.onEvent?(.data(baseusBytes("aa4201")))
            let count = radio.sent.count
            await session.refresh()
            #expect(session.state.eq == nil && !session.canWrite(Command.setEQ))
            #expect(radio.sent.count == count)
        }
    }
}

@Test @MainActor func baseusProDoesNotProbeWithoutBudsOrWriteAfterExpiry() async throws {
    let radio = BaseusRadio()
    radio.first = [baseusBytes("aa0200000001"), baseusBytes("aa4201")]
    let empty = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.05)
    await #expect(throws:ProtocolError.timeout(Command.battery)) { try await empty.open() }
    #expect(radio.sent.isEmpty)
    radio.first = [baseusBytes("aa0235004901")]
    radio.reply = { _ in [baseusBytes("aa4201")] }
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.06)
    defer { session.close() }
    try await session.open()
    for slot in [BatterySlot.left,.right] { session.state.batteries[slot]?.updatedAt = Date(timeIntervalSinceNow:-121) }
    #expect(!session.canWrite(Command.setEQ))
    await #expect(throws:ProtocolError.unsupported) { try await session.setEQ(2) }
    await session.refresh()
    #expect(!session.ready && session.state.batteries.isEmpty)
    #expect(radio.sent == [baseusBytes("ba42")])
}

@Test @MainActor func baseusMC1DelayedStateCannotConfirmAgainstRepeatedDump() async throws {
    let radio = BaseusRadio()
    var reads = 0
    radio.reply = { packet in
        switch Array(packet) {
        case [0xBA,2]: return [baseusBytes("aa0234004201")]
        case [0xBA,1]:
            reads += 1
            if reads == 2 { return [baseusBytes("aa2301"),baseusBytes("aa2300")] }
            return [baseusBytes("aa2300")]
        default: return [baseusBytes("aa2401")]
        }
    }
    let session = BaseusSession(transport:radio,name:"Bowie MC1",catalog:try ModelCatalog(),timeout:0.06)
    defer { session.close() }
    try await session.open()
    await #expect(throws:ProtocolError.readbackMismatch) { try await session.setFeature(.init("game",6),enabled:true) }
    #expect(session.state.switches[6] == false)
    #expect(radio.sent.filter { $0 == baseusBytes("ba2401") }.count == 1)
}

@Test @MainActor func baseusProOnlyCaseIsBatteryOnlyAndProbesAfterBudAppears() async throws {
    let radio = BaseusRadio()
    radio.first = [baseusBytes("aa273200"),baseusBytes("aa4201")]
    radio.reply = { _ in [baseusBytes("aa4202")] }
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.1)
    defer { session.close() }
    try await session.open()
    #expect(session.state.batteries[.enclosure]?.percent == 50)
    #expect(radio.sent.isEmpty && session.state.eq == nil && !session.canWrite(Command.setEQ))
    radio.onEvent?(.data(baseusBytes("aa0235004901")))
    await session.refresh()
    #expect(session.state.eq == 2 && session.canWrite(Command.setEQ))
    radio.onEvent?(.data(baseusBytes("aa0200000001")))
    await session.refresh()
    #expect(session.state.eq == nil && !session.canWrite(Command.setEQ))
    #expect(radio.sent == [baseusBytes("ba42")])
}

@Test @MainActor func baseusProQueryUsesLastMatchingResponseInBurst() async throws {
    let radio = BaseusRadio()
    radio.first = [baseusBytes("aa0235004901")]
    radio.reply = { _ in [baseusBytes("aa4201"),baseusBytes("aa4200")] }
    let session = BaseusSession(transport:radio,name:"Bass BP1 Pro",catalog:try ModelCatalog(),timeout:0.1)
    defer { session.close() }
    try await session.open()
    #expect(session.state.eq == 0)
}
