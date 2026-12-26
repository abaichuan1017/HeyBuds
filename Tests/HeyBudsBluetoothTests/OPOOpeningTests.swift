// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class OpeningRadio: EarbudTransport {
    var label = "BLE GATT"
    let serviceUUID = EarbudFamily.oppo.serviceUUID
    var onEvent: ((TransportEvent) -> Void)?
    var outgoing = [OPOFrame]()
    var timeRequest: [UInt8]? = []
    var closeOnHello = false
    var clockDuringClassic = false
    var inWrite = false
    func open() async throws {}
    func close() {}
    func deliver(_ frame: OPOFrame) throws {
        onEvent?(.data(try OPOFrameCodec.encode(frame)))
    }
    func send(_ bytes: Data) async throws {
        #expect(!inWrite)
        inWrite = true
        defer { inWrite = false }
        var codec = OPOFrameCodec()
        let value = try #require(codec.feed(bytes).first)
        outgoing.append(value)
        if closeOnHello {
            onEvent?(.closed(nil))
            return
        }
        if value.command == 0x8500 {
            if clockDuringClassic {
                let hello = try #require(outgoing.first)
                try deliver(OPOFrame(command: 0x8100, sequence: hello.sequence, payload: [0,1]))
            }
            return
        }
        if value.command == Command.capabilities && outgoing.count == 1 {
            if let timeRequest {
                try deliver(OPOFrame(command: 0x0500, sequence: 9, payload: timeRequest))
                try deliver(OPOFrame(command: 0x0500, sequence: 10, payload: timeRequest))
            }
            if clockDuringClassic { await Task.yield(); return }
        }
        let values: [UInt16: [UInt8]] = [
            Command.product: [0,0x14,0x44,6], Command.capabilities: [0,1], Command.battery: [0,1,1,77]
        ]
        try deliver(OPOFrame(command: value.command | 0x8000, sequence: value.sequence,
                             payload: values[value.command] ?? [0]))
    }
}

@MainActor @Test func opoTimeReplyUsesDocumentedShapeAndCurrentSequence() throws {
    let date = Date(timeIntervalSince1970: 0x12345678)
    var codec = OPOFrameCodec()
    let data = try OPOOpening.reply(sequence: 42, now: date)
    #expect(codec.feed(data) == [OPOFrame(command: 0x8500, sequence: 42, payload: [0,0x78,0x56,0x34,0x12])])
    for bytes: [UInt8] in [[0],[0,0,0,1],[0,0,0,0,0]] {
        #expect(!OPOOpening.isTimeRequest(OPOFrame(command: 0x0500, payload: bytes)))
    }
    #expect(!OPOOpening.isTimeRequest(OPOFrame(command: 0x0501)))
}

@MainActor @Test func opoEarlyBLEClockAndCapabilityReplyAvoidFixedSleeps() async throws {
    let radio = OpeningRadio()
    let session = DeviceSession(transport: radio, name: "OnePlus Nord Buds 3 Pro", catalog: try ModelCatalog())
    defer { session.close() }
    let start = ContinuousClock.now
    try await session.open()
    #expect(start.duration(to: .now) < .seconds(1.5))
    #expect(radio.outgoing.map(\.sequence) == [1,9,3,4])
    #expect(session.state.observedQueries.contains(Command.capabilities))
    #expect(radio.outgoing[1].command == 0x8500)
    #expect(session.state.productID == "064414" && session.state.batteries[.left]?.percent == 77)
}

@MainActor @Test func opoFailedBLEOpeningNeverSendsClockOrStartsQueries() async throws {
    let radio = OpeningRadio()
    radio.closeOnHello = true
    let session = DeviceSession(transport: radio, name: "OnePlus Nord Buds 3 Pro", catalog: try ModelCatalog())
    await #expect(throws: ProtocolError.disconnected) { try await session.open() }
    #expect(radio.outgoing.count == 1 && !session.ready)
}

@MainActor @Test func opoClassicCanAnswerTimeBeforeTheFirstQueryHasAReply() async throws {
    let radio = OpeningRadio()
    radio.label = "RFCOMM"
    radio.timeRequest = [0,0,0,0]
    radio.clockDuringClassic = true
    let session = DeviceSession(transport: radio, name: "OnePlus Nord Buds 3 Pro", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(radio.outgoing.filter { $0.command == 0x8500 }.map(\.sequence) == [9])
    #expect(session.state.observedQueries.contains(Command.capabilities))
}
