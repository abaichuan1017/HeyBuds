// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@Test func localBLEUniqueServiceAndPeerAreBothRequired() {
    let first = UUID(), second = UUID()
    let name = "Test headphones"
    let items: [(LocalService, UUID, String?)] = [(.jbl, first, name), (.battery, first, name), (.volume, second, "Other")]
    let match = AttachedBLE.resolve(name: name.lowercased(), inventory: items)
    #expect(match?.key == AttachedBLE.digest(first) && match?.services == [.jbl, .battery])
    #expect(AttachedBLE.resolve(name: name, inventory: items + [(.volume, second, name)]) == nil)
    #expect(AttachedBLE.resolve(name: name, inventory: items + [(.opoBLE, first, name)]) == nil)
    #expect(AttachedBLE.resolve(name: name, inventory: [(.gaia, first, name)]) == nil)
    #expect(AttachedBLE.resolve(name: name, inventory: [(.volume, first, nil)]) == nil)
    #expect(AttachedBLE.resolve(name: "Test", inventory: items) == nil)
    #expect(BLEControlProfile.local(.battery)?.write.isEmpty == true)
    #expect(BLEControlProfile.local(.opoBLE)?.service == LocalService.opo.uuid)
}

@MainActor private final class StandardRadio: StandardReader {
    let label = "Fake BLE"
    var serviceUUID: String?
    var onEvent: ((TransportEvent) -> Void)?
    var bytes: [UInt8] = [42, 0, 255]
    var writes: [Data] = []
    var freeze = false
    func open() async throws {}
    func close() {}
    func readStandardValue() async throws -> Data { Data(bytes) }
    func send(_ data: Data) async throws {
        guard serviceUUID == LocalService.volume.uuid, data.count == 2, data[1] == bytes[2],
              [UInt8(5), 6].contains(data[0]) else { throw ProtocolError.unsupported }
        writes.append(data)
        bytes[1] = data[0] == 6 ? 1 : 0
        if !freeze { bytes[2] &+= 1 }
    }
}

@MainActor @Test func localBLEStandardVolumeBindsBothIdentitiesAndChecksCounter() async throws {
    let r = StandardRadio()
    r.serviceUUID = LocalService.volume.uuid
    let peer = AttachedBLE.digest(UUID()), catalog = try ModelCatalog()
    #expect(throws: ProtocolError.unsupported) {
        try LocalSession(transport: r, catalog: catalog, service: .volume, saved: nil)
    }
    var session = try LocalSession(transport: r, catalog: catalog, service: .volume, saved: nil, peer: peer)
    defer { session.close() }
    try await session.open()
    #expect(session.available == [.mute] && r.writes.isEmpty)
    try await session.capture(.mute)
    try await session.testNext()
    try await session.testNext()
    #expect(r.writes == [Data([6,255]), Data([5,0])])
    #expect(session.profile.valid && session.availableFeatures.isEmpty)
    let saved = session.profile
    session.close()
    session = try LocalSession(transport: r, catalog: catalog, service: .volume, saved: saved, peer: peer)
    try await session.open()
    let mute = try #require(session.availableFeatures.first)
    #expect(try await session.setFeature(mute, enabled: true) == .confirmed)
    r.freeze = true
    await #expect(throws: ProtocolError.readbackMismatch) { try await session.setFeature(mute, enabled: false) }
    #expect(throws: ProtocolError.unsupported) {
        try LocalSession(transport: r, catalog: catalog, service: .volume, saved: session.profile, peer: AttachedBLE.digest(UUID()))
    }
    r.bytes = [20, 5, 1]
    await session.refresh()
    #expect(session.available.isEmpty && session.state.switches.isEmpty && session.availableFeatures.isEmpty)
    r.bytes = [20, 0, 1]
    await session.refresh()
    #expect(session.availableFeatures == [mute])
}

@MainActor @Test func localBLEStandardBatteryNeverWritesOrInventsSlots() async throws {
    let r = StandardRadio()
    r.serviceUUID = LocalService.battery.uuid
    r.bytes = [0]
    let session = try LocalSession(transport: r, catalog: ModelCatalog(), service: .battery,
                                   saved: nil, peer: AttachedBLE.digest(UUID()))
    defer { session.close() }
    try await session.open()
    #expect(session.model?.singleBattery == true && session.state.batteries[.left]?.percent == 0)
    #expect(session.available.isEmpty && session.state.batteries.count == 1)
    await #expect(throws: ProtocolError.unsupported) { try await session.capture(.mute) }
    r.bytes = [101]
    await session.refresh()
    #expect(session.state.batteries.isEmpty && r.writes.isEmpty)
}
