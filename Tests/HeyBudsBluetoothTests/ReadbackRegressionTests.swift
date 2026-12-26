import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@Test @MainActor func truncatedOppoReadbackNeverConfirmsCachedValue() async throws {
    let radio=MockTransport()
    let s=DeviceSession(transport:radio,name:"OPPO Enco Air5 Pro",catalog:try ModelCatalog())
    defer { s.close() };try await s.open()
    radio.handler={ frame in
        switch frame.command {
        case Command.noise:return [0,1,1,0x10,0]
        case Command.equalizer,Command.spatial,Command.gameSound:return [0,0]
        case Command.switches:return [0,1,4,1]
        default:return [0]
        }
    }
    for c in [Command.noise,Command.equalizer,Command.spatial,Command.gameSound,Command.switches] { _ = try await s.query(c) }
    radio.handler={ _ in [0] }
    let writes:[() async throws -> WriteOutcome]=[
        { try await s.setNoise(.deep) },{ try await s.setEQ(0) },
        { try await s.setSpatial(0) },{ try await s.setGameSound(0) },
        { try await s.setFeature(FeatureDefinition("wear",4),enabled:true) }
    ]
    for write in writes {
        do { _ = try await write();Issue.record("Truncated response confirmed cached state") }
        catch { #expect(error as? ProtocolError == .invalidPayload) }
    }
    #expect(s.state.noise == .deep && s.state.eq == 0 && s.state.switches[4] == true)
}

@Test @MainActor func unknownNoiseMaskCannotConfirmCachedMode() async throws {
    let radio=MockTransport()
    let session=DeviceSession(transport:radio,name:"OPPO Enco Air5 Pro",catalog:try ModelCatalog())
    defer { session.close() };try await session.open();_ = try await session.query(Command.noise)
    radio.handler={ $0.command == Command.noise ? [0,1,1,0xFF,0xFF] : [0] }
    do { _ = try await session.setNoise(.deep);Issue.record("Unknown mask confirmed cached mode") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
}

@Test @MainActor func oppoCustomEQConfirmsOnlyTheEditedOrNewlyAssignedSlot() async throws {
    let radio=MockTransport()
    let session=DeviceSession(transport:radio,name:"OPPO Enco Air5 Pro",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    let frequencies=try #require(session.model?.customEQFrequencies)
    let requested=CustomEQEntry(name:"Mix",frequencies:frequencies,gains:Array(repeating:2,count:frequencies.count))
    func row(_ id:UInt8,gain:UInt8=2,selected:UInt8=0) -> [UInt8] {
        var bytes:[UInt8]=[selected,0xFA,6,id,3,77,105,120,UInt8(frequencies.count)]
        for hz in frequencies { bytes += [UInt8(truncatingIfNeeded:hz),UInt8(hz>>8),gain] }
        return bytes
    }
    var response:[UInt8]=[0,2]+row(4,gain:1)+row(8)
    radio.handler={ $0.command == Command.customEQ ? response : [0] }
    _ = try await session.query(Command.customEQ)

    // Slot 8 already matches. It cannot confirm an edit to slot 4 or a new preset.
    var edit=requested
    edit.id=4
    await #expect(throws:ProtocolError.readbackMismatch) { try await session.saveEQ(edit) }
    await #expect(throws:ProtocolError.readbackMismatch) { try await session.saveEQ(requested) }
    response=[0,2]+row(8)+row(4,selected:1)
    #expect(try await session.saveEQ(edit) == .confirmed)

    let previous=response
    for invalid in [row(0),row(8),row(12,gain:1)] {
        response=[0,3]+row(4)+row(8)+invalid
        await #expect(throws:ProtocolError.readbackMismatch) { try await session.saveEQ(requested) }
        response=previous
        _ = try await session.query(Command.customEQ)
    }
    let before=radio.commands.count
    response=[0,3]+row(12)+row(8)+row(4,selected:1)
    #expect(try await session.saveEQ(requested) == .confirmed)
    #expect(radio.commands.dropFirst(before).map(\.command) == [Command.setCustomEQ,Command.customEQ])
    #expect(session.state.customEQ.map(\.id) == [12,8,4])
}

@Test @MainActor func t500ConfirmationRequiresReportAfterWrite() async throws {
    let radio=MockTransport(),s=DeviceSession(transport:radio,name:"T500",catalog:try ModelCatalog(),overrideID:"066452",family:.oppo)
    radio.handler={ frame in
        frame.command == Command.product ? [0,0x52,0x64,6] : [0]
    }
    defer { s.close() };try await s.open()
    let report=try OPOFrameCodec.encode(OPOFrame(command:0x0204,payload:[3,1,1,8]))
    radio.onEvent?(.data(report))
    #expect(s.state.noise == .deep)
    do { _ = try await s.setNoise(.deep);Issue.record("Cached T500 notification confirmed a new write") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    radio.handler={ frame in
        if frame.command == Command.setNoise { radio.onEvent?(.data(report)) }
        return [0]
    }
    #expect(try await s.setNoise(.deep) == .confirmed)
}

@Test @MainActor func unknownFamilyNeverOpensTransportEvenWithOverride() async throws {
    let radio=MockTransport(),s=DeviceSession(transport:radio,name:"Renamed device",catalog:try ModelCatalog(),overrideID:"06EC10")
    do { try await s.open();Issue.record("Guessed a protocol from the model override") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(!radio.active && radio.commands.isEmpty)
}
