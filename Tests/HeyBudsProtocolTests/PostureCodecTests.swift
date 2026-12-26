import Foundation
import Testing
@testable import HeyBudsProtocol

@Test func postureRequiresActualProductAndFirmwareAndNeverEntersOrdinaryQueries() throws {
    let catalog = try ModelCatalog()
    for (id, count) in [("062014", 3), ("067410", 3), ("064014", 3), ("067814", 4), ("06EC10", 4), ("06E410", 0)] {
        let model = try #require(catalog.model(id: id))
        var state = DeviceState()
        state.productID = id
        #expect(PostureCodec.settings(for: model, state: state).isEmpty)
        state.supportedCommands = CapabilityBitmap.decode([0, 0, 0, 0, 0, 0, 1])
        #expect(PostureCodec.settings(for: model, state: state).count == count)
        state.productID = "FFFFFF"
        #expect(PostureCodec.settings(for: model, state: state).isEmpty)
        let ids = FeatureCodec.switchQuery(model: model).dropFirst()
        #expect(Set(ids).isDisjoint(with: [0x22, 0x23, 0x24, 0x3C]))
    }
    #expect(Command.safeQueries.isDisjoint(with: [PostureCodec.history, PostureCodec.calibration]))
}

@Test func postureHistoryExcludesUnknownAndRejectsCorruptPages() throws {
    let start = Date(timeIntervalSince1970: 0x01020304)
    let request = try PostureCodec.since(start)
    #expect(request == [4,3,2,1,0,0,0,0])
    let raw: [UInt8] = [3,1,4,3,2,1, 0x58,2, 120,0, 60,0, 90,0]
    let hour = try #require(PostureCodec.page(raw, from: start, through: start)[start])
    #expect(hour.worn == 780 && hour.down == 180)
    #expect(try PostureCodec.page(raw, from: start.addingTimeInterval(1), through: .distantFuture).isEmpty)
    var impossible = raw
    impossible[7] = 255
    for invalid in [Array(raw.dropLast()), [3,2], [1,0], impossible, raw + [0]] {
        #expect(throws: ProtocolError.invalidPayload) { try PostureCodec.page(invalid, from: start, through: start) }
    }
    for invalid: [UInt8] in [[0,1,34,2], [0,1,35,1], [0,2,34,0,34,1], [0,1,34]] {
        #expect(throws: ProtocolError.invalidPayload) { try PostureCodec.switches(invalid, allowed: [34]) }
    }
}
