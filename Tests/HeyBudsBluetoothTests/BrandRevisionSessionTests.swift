import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class RevisionRadio: EarbudTransport {
    var onEvent: ((TransportEvent)->Void)?
    let label = "Synthetic"
    var serviceUUID: String?
    var sent = [BrandFrame]()
    var codec: BrandFrameCodec
    var reply: (BrandFrame) -> BrandFrame? = { _ in nil }
    var onOpen: (() throws -> Void)?
    let bes: Bool
    init(_ family: EarbudFamily, bes: Bool = false) {
        serviceUUID = family.serviceUUID
        self.bes = bes
        codec = BrandFrameCodec(family:family)
    }
    func open() async throws { try onOpen?() }
    func close() {}
    func send(_ data: Data) async throws {
        let frame: BrandFrame
        let b = Array(data)
        switch codec.family {
        case .edifier:
            let bytes = bes ? b[5..<(b.count-1)].map { $0 ^ 0xA5 } : Array(b[3..<(b.count-2)])
            frame = BrandFrame(UInt16(b[2]), bytes)
        case .vivo:
            frame = BrandFrame(UInt16(b[2])*256+UInt16(b[3]),Array(b.dropFirst(4)))
        default:
            guard let next = codec.feed(data).first else { throw ProtocolError.invalidPayload }
            frame = next
        }
        sent.append(frame)
        if let response = reply(frame) { try emit(response) }
    }
    func emit(_ frame: BrandFrame) throws {
        let data: Data
        switch codec.family {
        case .edifier:
            var bytes = Array(try bes ? W830Codec.encode(frame) : codec.encode(frame))
            bytes[0] = 0xBB
            if bes {
                bytes[bytes.count-1] = bytes.dropLast().reduce(UInt8(0),&+)
            } else {
                let sum = bytes.dropLast(2).reduce(UInt16(8217)) { $0 &+ UInt16($1) }
                bytes[bytes.count-2] = UInt8(sum >> 8)
                bytes[bytes.count-1] = UInt8(truncatingIfNeeded:sum)
            }
            data = Data(bytes)
        case .vivo: data = BrandFrameCodec.vivoPacket(frame)
        default: data = try codec.encode(frame)
        }
        onEvent?(.data(data))
    }
}

@Test @MainActor func freeProRequiresHandshakeAndQueriesAfterWrites() async throws {
    let radio = RevisionRadio(.edifier)
    let s = DeviceSession(transport:radio,name:"花再 Free Pro",catalog:try ModelCatalog())
    defer { s.close() }
    radio.reply = { _ in BrandFrame(0xD8,[0]) }
    await #expect(throws:ProtocolError.invalidPayload) { try await s.open() }
    #expect(radio.sent.map(\.command) == [0xD8])
    #expect(radio.onEvent == nil)
    var noise: UInt8 = 2
    radio.reply = { frame in
        switch frame.command {
        case 0xD8: return BrandFrame(0xD8,Array(repeating:0,count:21))
        case 0xD0: return BrandFrame(0xD0,[66])
        case 0xCC: return BrandFrame(0xCC,[noise,6])
        case 0xC1: noise = frame.payload[0]; return BrandFrame(0xC1,[0])
        default: return BrandFrame(frame.command,[1])
        }
    }
    try await s.open()
    await s.refresh()
    #expect(s.gameFeature != nil && s.state.eq == 1)
    #expect(try await s.setNoise(.transparency) == .confirmed)
    #expect(radio.sent.suffix(2).map(\.command) == [0xC1,0xCC])
    await #expect(throws:ProtocolError.unsupported) { try await s.setNoise(.off) }
}

@Test @MainActor func besScenePreservesTrailingByteAndRequiresFreshStatus() async throws {
    let radio = RevisionRadio(.edifier,bes:true)
    let s = DeviceSession(transport:radio,name:"W830NB",catalog:try ModelCatalog())
    defer { s.close() }
    var scene: UInt8 = 0
    var noise: [UInt8] = [27,5,8]
    radio.reply = { frame in
        switch frame.command {
        case 8: return BrandFrame(8,[scene,42])
        case 9: scene = frame.payload[0]; return nil
        case 0xCC: return BrandFrame(0xCC,noise)
        case 0xC1: noise = frame.payload; return nil
        case 0xD5: return BrandFrame(0xD5,[2])
        default: return BrandFrame(0xD0,[44])
        }
    }
    try await s.open()
    await s.refresh()
    #expect(s.state.edifierAmbient == 2 && s.state.eq == 2)
    #expect(try await s.setSpatial(1) == .confirmed)
    #expect(radio.sent.suffix(2).map(\.payload) == [[1,42],[]])
    try radio.emit(BrandFrame(0xCC,[27,1]))
    #expect(s.state.edifierAmbient == nil)
    #expect(try await s.setNoise(.transparency) == .confirmed)
    #expect(radio.sent.suffix(2).map(\.payload) == [[27,5,8],[]])
}

@Test @MainActor func huaweiBatteryAndDeviceInitiatedCapabilityExchange() async throws {
    let radio = RevisionRadio(.huawei)
    let catalog = try ModelCatalog()
    radio.reply = { $0.command == 0x0108 ? BrandFrame(0x0108,[2,3,40,44,60]) : nil }
    let legacy = DeviceSession(transport:radio,name:"FreeBuds 3",catalog:catalog)
    try await legacy.open()
    #expect(legacy.state.batteries[.right]?.percent == 44 && !legacy.canWrite(Command.setNoise))
    legacy.close()
    let s = DeviceSession(transport:radio,name:"FreeBuds 5i",catalog:catalog)
    defer { s.close() }
    try await s.open()
    try radio.emit(BrandFrame(0x0A0E,[1,0]))
    try await Task.sleep(for:.milliseconds(30))
    #expect(radio.sent.last == BrandFrame(0x0A0E,[2,1,0]))
}

@Test @MainActor func honorUsesOwnDualCommandsAndRejectsUnwornANC() async throws {
    let radio = RevisionRadio(.huawei)
    let s = DeviceSession(transport:radio,name:"HONOR Earbuds X10 Pro",catalog:try ModelCatalog())
    defer { s.close() }
    var dual: UInt8 = 0
    radio.reply = { frame in
        switch frame.command {
        case 0x0108: return BrandFrame(0x0108,[2,3,52,41,53])
        case 0x2B2A: return BrandFrame(0x2B2A,[1,2,2,0])
        case 0x2B04: return BrandFrame(0x2B04,[2,1,3])
        case 0x2B2E: return BrandFrame(0x2B2E,[1,1,dual])
        case 0x2B2F: dual = frame.payload[2]; return nil
        default: return nil
        }
    }
    try await s.open()
    await s.refresh()
    await #expect(throws:ProtocolError.rejected(3)) { try await s.setNoise(.anc) }
    #expect(s.ready && radio.sent.last?.payload == [1,2,1,2])
    let previous = radio.reply
    radio.reply = { frame in
        frame.command == 0x2B04 ? BrandFrame(0x2B04,[2,1,0,127,1,1]) : previous(frame)
    }
    await #expect(throws:ProtocolError.invalidPayload) { try await s.setNoise(.anc) }
    #expect(s.ready && radio.sent.last?.command == 0x2B04)
    #expect(!s.canQuery(Command.hosts))
    #expect(try await s.setFeature(FeatureDefinition("dual",17),enabled:true) == .confirmed)
    #expect(radio.sent.suffix(2).map(\.command) == [0x2B2F,0x2B2E])
}

@Test @MainActor func wingcloudWaitIsCancellableAndNeverTransmits() async throws {
    let radio = RevisionRadio(.huawei)
    let s = DeviceSession(transport:radio,name:"HONOR CHOICE X5s Pro",catalog:try ModelCatalog())
    defer { s.close() }
    let task = Task { try await s.open() }
    try await Task.sleep(for:.milliseconds(25))
    task.cancel()
    await #expect(throws:CancellationError.self) { try await task.value }
    s.close()
    radio.onOpen = { [weak radio] in try radio?.emit(BrandFrame(0x0127,[2,3,44,49,0])) }
    try await s.open()
    await s.refresh()
    #expect(s.ready && radio.sent.isEmpty && !s.canWrite(Command.setNoise))
    #expect(s.state.batteries[.enclosure] == nil)
}

@Test @MainActor func vivoGattLimitsQueriesToSupportedModelAndDoesNotInferDual() async throws {
    let radio = RevisionRadio(.vivo)
    radio.serviceUUID = BLEControlProfile.vivoTWS5.service
    let s = DeviceSession(transport:radio,name:"vivo TWS 5",catalog:try ModelCatalog())
    defer { s.close() }
    radio.reply = { frame in
        switch frame.command {
        case 0x0300: return BrandFrame(0x8300,[0])
        case 0x0207: return BrandFrame(0x8207,[0,52,22,255,0])
        case 0x0230: return BrandFrame(0x8230,[0,2,3,1])
        case 0x0249: return BrandFrame(0x8249,[0,0])
        default: return nil
        }
    }
    try await s.open()
    await s.refresh()
    #expect(s.state.noise == .transparency && s.state.switches[17] == nil)
    #expect(radio.sent.map(\.command) == [0x0300,0x0207,0x0207,0x0230,0x0249])
    #expect(!s.canWrite(Command.find))
}

@Test @MainActor func exactBrandMismatchNeverSendsAProbe() async throws {
    let catalog = try ModelCatalog()
    for (family,name) in [(EarbudFamily.edifier,"FreeBuds 7"),(.vivo,"W830NB"),(.huawei,"花再 Free Pro"),(.vivo,"vivo TWS 5")] {
        let radio = RevisionRadio(family)
        if name == "vivo TWS 5" { radio.serviceUUID = EarbudFamily.edifier.serviceUUID }
        let session = BrandSession(transport:radio,name:name,catalog:catalog,family:family,overrideID:nil)
        defer { session.close() }
        await #expect(throws:ProtocolError.unsupported) { try await session.open() }
        #expect(radio.sent.isEmpty)
    }
}

@Test @MainActor func vivoGattOldCallbackCannotSeedReopenedSession() async throws {
    let radio = RevisionRadio(.vivo)
    radio.serviceUUID = BLEControlProfile.vivoTWS5.service
    let session = DeviceSession(transport:radio,name:"vivo TWS 5",catalog:try ModelCatalog())
    defer { session.close() }
    radio.reply = { frame in
        frame.command == 0x0300 ? BrandFrame(0x8300,[0]) : BrandFrame(0x8207,[0,53,52,255,0])
    }
    try await session.open()
    let old = radio.onEvent
    session.close()
    try await session.open()
    old?(.data(BrandFrameCodec.vivoPacket(BrandFrame(0x8207,[0,99,99,99,0]))))
    old?(.closed("stale"))
    #expect(session.ready && session.state.batteries[.left]?.percent == 53)
}

@Test @MainActor func vivoGattTimeoutRetiresOnlyTheMissingFieldUntilReconnect() async throws {
    let radio = RevisionRadio(.vivo)
    radio.serviceUUID = BLEControlProfile.vivoTWS5.service
    let session = BrandSession(transport: radio, name: "vivo TWS 5", catalog: try ModelCatalog(), family: .vivo, overrideID: nil)
    defer { session.close() }
    var drop: UInt16?
    radio.reply = { frame in
        guard frame.command != drop else { return nil }
        switch frame.command {
        case 0x0300: return BrandFrame(0x8300,[0])
        case 0x0207: return BrandFrame(0x8207,[0,50,39,255,0])
        case 0x0230: return BrandFrame(0x8230,[0,1])
        case 0x0249: return BrandFrame(0x8249,[0,0])
        default: return nil
        }
    }
    try await session.open()
    await session.refresh()
    #expect(session.state.noise == .off)
    for command: UInt16 in [0x8203,0x8251,0x8252,0x8509] {
        try radio.emit(BrandFrame(command,[0,1]))
    }
    #expect(session.state.switches.isEmpty)
    let game = FeatureDefinition("game",6)
    #expect(!session.canSetFeature(game))
    await #expect(throws: ProtocolError.unsupported) { try await session.setFeature(game,enabled:true) }
    drop = 0x0230
    await session.refresh()
    try radio.emit(BrandFrame(0x8230,[0,0]))
    #expect(session.ready && session.state.noise == nil && !session.canQuery(Command.noise))
    #expect(session.canQuery(Command.battery) && session.canQuery(Command.hosts))
    await #expect(throws: ProtocolError.unsupported) { try await session.setNoise(.anc) }
    drop = 0x0249
    await session.refresh()
    try radio.emit(BrandFrame(0x8249,[0,0]))
    #expect(!session.state.observedQueries.contains(Command.hosts) && !session.canQuery(Command.hosts))
    #expect(session.state.batteries[.left]?.percent == 50)
    #expect(radio.sent.filter { $0.command == 0x0230 }.count == 2)
    #expect(!radio.sent.contains { [0x0151,0x0509,0x0130].contains($0.command) })
    session.close()
    drop = nil
    try await session.open()
    await session.refresh()
    #expect(session.state.noise == .off && session.state.observedQueries.contains(Command.hosts))
}
