import Foundation
import Testing
@testable import HeyBudsBluetooth
@testable import HeyBudsProtocol

@Test func px8S2IdentityAndEndpointsMustBeUnambiguous() throws {
    let catalog = try ModelCatalog()
    for name in ["Px8 S2", "Bowers & Wilkins Px8 S2"] {
        #expect(catalog.model(productID:nil, name:name)?.id == Px8S2Protocol.modelID)
        let candidate = DeviceCandidate(id:name, name:name, audioConnected:false, classicAddress:nil)
        #expect(candidate.bleNameKey == Px8S2Protocol.modelID)
        #expect(catalog.family(name:name) == .bowersWilkins)
        #expect(EarbudFamily.bowersWilkins.transportKinds(for:name) == ["BLE"])
    }
    var scan = Px8S2Discovery()
    for name in ["Px8", "Px8 S2 Pro", "Px7 S2e", "LE_BWHP", "Bowers & Wilkins"] {
        #expect(!Px8S2Protocol.matches(name))
        let candidate = DeviceCandidate(id:name, name:name, audioConnected:false, classicAddress:nil)
        #expect(candidate.bleNameKey != Px8S2Protocol.modelID)
        #expect(catalog.family(name:name) == nil)
        scan.observe(id:UUID(), advertisedName:name)
    }
    let id = UUID()
    scan.observe(id:id, advertisedName:nil)
    #expect(scan.soleCandidate == nil)
    scan.observe(id:id, advertisedName:"Px8 S2")
    scan.observe(id:id, advertisedName:"PX8 S2")
    #expect(scan.soleCandidate == id && !scan.ambiguous)
    scan.observe(id:UUID(), advertisedName:"Bowers & Wilkins Px8 S2")
    #expect(scan.ambiguous)
    #expect(scan.soleCandidate == nil)
    let service = NSObject(), other = NSObject()
    let a = ObjectIdentifier(service), b = ObjectIdentifier(other)
    #expect(Px8S2Discovery.isUniquePair(requests:[a], responses:[a]))
    #expect(!Px8S2Discovery.isUniquePair(requests:[a], responses:[b]))
    #expect(!Px8S2Discovery.isUniquePair(requests:[a,b], responses:[a]))
    #expect(!Px8S2Discovery.isUniquePair(requests:[a], responses:[]))
}

@Test func px8S2ScalarBoundsAndNoNotificationConfirmation() throws {
    #expect(try Px8S2Protocol.get(.battery) == Data([4,11,18,12,8]))
    #expect(try Px8S2Protocol.get(.charging) == Data([4,11,18,11,8]))
    #expect(try Px8S2Protocol.get(.noise) == Data([4,11,18,1,3]))
    for (index,mode) in [NoiseMode.off,.anc,.transparency].enumerated() {
        let packet = try Px8S2Protocol.set(mode)
        #expect(packet == Data([7,11,0x92,2,3,1,0,UInt8(index)]))
        #expect(Px8S2Protocol.permittedRequest(packet))
    }
    #expect(!Px8S2Protocol.permittedRequest(Data([7,11,0x92,2,3,1,0,3])))
    #expect(!Px8S2Protocol.permittedRequest(Data([4,11,18,2,8])))
    #expect(throws:ProtocolError.unsupported) { try Px8S2Protocol.set(.adaptive) }
    let battery = Data([12,0x92,12,8,0,0,2,0,0xCC,96])
    #expect(Px8S2Protocol.reply(battery)?.percent == 96)
    for length in 0..<battery.count { #expect(Px8S2Protocol.reply(battery.prefix(length)) == nil) }
    #expect(Px8S2Protocol.reply(battery + Data([0])) == nil)
    #expect(Px8S2Protocol.reply(Data([12,0x92,12,8,0,0,1,0,101]))?.percent == nil)
    #expect(Px8S2Protocol.reply(Data([12,0x92,11,8,0,0,1,0,1]))?.charging == nil)
    #expect(Px8S2Protocol.reply(Data([13,0x92,1,3,1,0,1])) == nil)
    for payload:[UInt8] in [[3],[0xC3],[1,2],[0xD0,255],[0xCD,1,1]] {
        #expect(Px8S2Protocol.reply(Data([12,0x92,1,3,0,0,UInt8(payload.count),0]+payload))?.mode == nil)
    }
    #expect(Px8S2Protocol.reply(Data([12,0x92,1,3,6,0,1,0,1]))?.mode == nil)
}

@MainActor private final class Px8S2Radio: EarbudTransport {
    var onEvent: ((TransportEvent) -> Void)?
    let label = "Synthetic RPC"
    var mode: UInt8 = 0
    var ignoreWrite = false
    var commands: [Data] = []
    func open() async throws {}
    func close() {}
    func send(_ bytes:Data) async throws {
        commands.append(bytes)
        let value: UInt8
        switch (bytes[4],bytes[3]) {
        case (8,12): value = 86
        case (8,11): value = 0xC3
        case (3,1): value = mode
        case (3,2):
            if !ignoreWrite { mode = bytes[7] }
            onEvent?(.data(Data([13,0x92,1,3,1,0,bytes[7]])))
            onEvent?(.data(Data([12,0x12,2,3,0])))
            return
        default: throw ProtocolError.unsupported
        }
        // An unrelated reply in the same namespace is not a match.
        onEvent?(.data(Data([12,0x12,2,3,0])))
        onEvent?(.data(Data([12,0x92,bytes[3],bytes[4],0,0,1,0,value])))
    }
}

@Test @MainActor func px8S2NoiseNeedsGetAndUnsupportedModeLeavesBattery() async throws {
    let radio = Px8S2Radio()
    let s = DeviceSession(transport:radio, name:"Px8 S2", catalog:try ModelCatalog())
    try await s.open(); defer { s.close() }
    #expect(s.state.batteries[.left]?.percent == 86 && s.state.batteries[.left]?.charging == true)
    #expect(s.state.noise == .off)
    #expect(try await s.setNoise(.transparency) == .confirmed)
    #expect(radio.commands.last == Data([4,11,18,1,3]))
    radio.ignoreWrite = true
    await #expect(throws:ProtocolError.readbackMismatch) { try await s.setNoise(.anc) }
    #expect(s.state.noise == .transparency)
    radio.mode = 3
    await s.refresh()
    #expect(s.state.noise == nil && !s.canWrite(Command.setNoise))
    #expect(s.state.batteries[.left]?.percent == 86)
    let unknown = Px8S2Session(transport:radio,name:"LE_BWHP",catalog:try ModelCatalog())
    let count = radio.commands.count
    await #expect(throws:ProtocolError.unsupported) { try await unknown.open() }
    #expect(radio.commands.count == count)
}
