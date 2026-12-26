// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class LearningNoiseRadio: EarbudTransport {
    let label = "Synthetic learning endpoint"
    let service: LocalService
    var serviceUUID: String? { service.uuid }
    var onEvent: ((TransportEvent) -> Void)?
    var noise: [UInt8]
    var writes: [[UInt8]] = []
    var corruptRestore = false
    init(_ service: LocalService, _ noise: [UInt8]) {
        self.service = service
        self.noise = noise
    }
    func open() async throws {}
    func close() {}
    func send(_ data: Data) async throws {
        switch service {
        case .jbl:
            guard data == Data([0xAA,0x91,1,0x11]) else { throw ProtocolError.unsupported }
            onEvent?(.data(Data([0xAA,0x91,7,0x12]+noise)))
        case .edifier:
            let bytes = Array(data)
            if bytes[2] == 0xC1 {
                let body = Array(bytes[3..<(bytes.count-2)])
                writes.append(body)
                noise = body + (corruptRestore ? [6] : [])
                return
            }
            let body: [UInt8] = bytes[2] == 0xD0 ? [80] : noise
            var reply = [0xBB,UInt8(body.count+1),bytes[2]] + body
            let checksum = reply.reduce(UInt16(8217)) { $0 &+ UInt16($1) }
            reply += [UInt8(checksum >> 8),UInt8(truncatingIfNeeded:checksum)]
            onEvent?(.data(Data(reply)))
        case .gaia:
            var codec = BrandFrameCodec(family:.vivo)
            let frame = try #require(codec.feed(data).first)
            let body: [UInt8]
            switch frame.command {
            case 0x0300: body = [0]
            case 0x0207: body = [0,55,51,255,0]
            case 0x0230: body = [0] + noise
            case 0x0130:
                writes.append(frame.payload)
                noise = frame.payload
                if corruptRestore { noise[2] = 2 }
                return
            default: body = [1]
            }
            onEvent?(.data(try codec.encode(BrandFrame(frame.command | 0x8000,body))))
        default: throw ProtocolError.unsupported
        }
    }
}

@Test @MainActor func learningChecksCompleteNoiseParametersBeforeAndAfterWriting() async throws {
    for service in [LocalService.gaia, .edifier] {
        let gaia = service == .gaia
        let off: [UInt8] = gaia ? [1,3,1] : [1]
        let anc: [UInt8] = gaia ? [0,3,1] : [2]
        let radio = LearningNoiseRadio(service, gaia ? [1,4] : [1,6])
        let session = try DeviceSession(transport:radio,catalog:ModelCatalog(),service:service,saved:nil)
        defer { session.close() }
        try await session.open()
        let link = try #require(session.local)
        #expect(!link.eligible(.listening))
        await #expect(throws:ProtocolError.unsupported) { try await link.capture(.listening) }
        #expect(radio.writes.isEmpty)
        radio.noise = off
        await session.refresh()
        try await link.capture(.listening)
        radio.noise = anc
        try await link.capture(.listening)
        try await link.testNext()
        #expect(link.awaitingRestore && radio.writes == [off])
        radio.corruptRestore = true
        await #expect(throws:ProtocolError.invalidPayload) { try await link.testNext() }
        #expect(link.awaitingRestore && link.profile.verified.isEmpty && radio.writes == [off,anc])
    }
}

@Test @MainActor func learningJBLTalkThruIsReadOnlyUntilManualModeChange() async throws {
    let radio = LearningNoiseRadio(.jbl,[1,0,2,0,3,1])
    let peer = Data(repeating:3,count:32).base64EncodedString()
    let session = try DeviceSession(transport:radio,catalog:ModelCatalog(),service:.jbl,saved:nil,peer:peer)
    defer { session.close() }
    try await session.open()
    let link = try #require(session.local)
    #expect(session.ready && session.state.noise == .talkThru && !link.eligible(.listening))
    await #expect(throws:ProtocolError.unsupported) { try await link.capture(.listening) }
    radio.noise = [1,0,2,1,3,0]
    await session.refresh()
    #expect(session.state.noise == .transparency && link.eligible(.listening))
}
