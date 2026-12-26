import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class BrandRadio:EarbudTransport {
    var onEvent:((TransportEvent)->Void)?
    let label="Mock brand transport"
    var serviceUUID:String? { family.serviceUUID }
    let family:EarbudFamily
    var decoder:BrandFrameCodec
    var active=false
    var packets:[Data]=[]
    var commands:[BrandFrame]=[]
    var response:((BrandFrame)->BrandFrame?)?
    var onHostQuery:(() async throws -> Void)?
    var ignore=false
    init(_ family:EarbudFamily,version:UInt8=4) { self.family=family;decoder=BrandFrameCodec(family:family,gaiaVersion:version) }
    func open() async throws { active=true }
    func close() { active=false }
    func send(_ data:Data) async throws {
        guard active else { throw ProtocolError.disconnected }
        packets.append(data)
        if ignore { return }
        // Edifier request headers differ from responses; use its documented request fields.
        let frames:[BrandFrame]
        if family == .edifier {
            let b=Array(data);frames=[BrandFrame(UInt16(b[2]),Array(b[3..<b.count-2]))]
        } else { frames=decoder.feed(data) }
        for frame in frames {
            commands.append(frame)
            if family == .huawei,frame.command == 0x2B31,let onHostQuery {
                try await onHostQuery()
                continue
            }
            let answer:BrandFrame?
            if let response { answer=response(frame) }
            else {
                switch (family,frame.command) {
                case (.vivo,0x0300):answer=BrandFrame(0x8300,[0])
                case (.vivo,0x0207):answer=BrandFrame(0x8207,[0,40,0,255,1])
                case (.vivo,0x0230):answer=BrandFrame(0x8230,[0,1,4])
                case (.vivo,0x0203):answer=BrandFrame(0x8203,[0,1])
                case (.vivo,0x0218):answer=BrandFrame(0x8218,[0,0])
                case (.vivo,0x0239):answer=BrandFrame(0x8239,[0,0,1])
                case (.vivo,0x020D):answer=BrandFrame(0x820D,[0,4])
                case (.vivo,0x0251):answer=BrandFrame(0x8251,[0,0])
                case (.vivo,0x0252):answer=BrandFrame(0x8252,[0,1])
                case (.vivo,0x021C):answer=BrandFrame(0x821C,[0,49,46,50])
                case (.vivo,0x0249):answer=BrandFrame(0x8249,[0,0])
                case (.huawei,0x0108):answer=BrandFrame(0x0108,[2,3,40,0,255])
                case (.huawei,0x2B2A):answer=BrandFrame(0x2B2A,[1,2,2,1])
                case (.huawei,0x2B4A):answer=BrandFrame(0x2B4A,[1,1,1,2,1,5])
                case (.huawei,0x2B11),(.huawei,0x2B2F):answer=BrandFrame(frame.command,[1,1,1])
                case (.huawei,0x2B6C):answer=BrandFrame(0x2B6C,[2,1,0])
                case (.huawei,0x2B31):answer=BrandFrame(0x2B31,[2,1,0])
                case (.edifier,0xD0):answer=BrandFrame(0xD0,[50])
                case (.edifier,0xCC):answer=BrandFrame(0xCC,[1])
                case (.xiaomi,2) where frame.sequence == 0x50:answer=BrandFrame(2,[1]+(try XiaomiAuth.response(Array(frame.payload.dropFirst()))),sequence:0x50)
                case (.xiaomi,2):answer=BrandFrame(2,[2,2,4,7,50,60,70],sequence:frame.sequence)
                default:answer=nil
                }
            }
            if let answer { try emit(answer) }
        }
    }
    func emit(_ frame:BrandFrame) throws {
        let data:Data
        if family == .edifier {
            var b:[UInt8]=[0xBB,UInt8(frame.payload.count+1),UInt8(frame.command)]+frame.payload
            let sum=b.reduce(UInt16(8217)) { $0 &+ UInt16($1) };b += [UInt8(sum>>8),UInt8(truncatingIfNeeded:sum)];data=Data(b)
        } else { data=try decoder.encode(frame) }
        onEvent?(.data(data))
    }
}
@Test @MainActor func vivoSessionUsesItsOwnHandshakeAndNeverOppoPackets() async throws {
    let t=BrandRadio(.vivo,version:3),c=try ModelCatalog()
    let s=DeviceSession(transport:t,name:"vivo TWS 3e",catalog:c)
    defer { s.close() };try await s.open()
    #expect(s.ready && s.model?.family == .vivo)
    #expect(s.state.batteries[.right]?.percent == 0 && s.state.batteries[.enclosure] == nil)
    #expect(t.commands.first?.command == 0x0300)
    #expect(t.commands.map(\.command) == [0x0300,0x0202,0x0203,0x0204,0x0205,0x0206,0x0207])
    #expect(t.packets.allSatisfy { $0.first == 0xFF })
    #expect(s.canWrite(Command.find))
    #expect(!s.canWrite(Command.setBass))
    #expect(!s.canQuery(Command.priority))
    s.close();#expect(!s.ready && s.state.batteries.isEmpty)
}
@Test @MainActor func huaweiReadbackSelectsItsModelSpecificNoiseLevel() async throws {
    let t=BrandRadio(.huawei),s=DeviceSession(transport:t,name:"FreeBuds Pro 3",catalog:try ModelCatalog())
    defer { s.close() };try await s.open();await s.refresh()
    #expect(s.state.noise == .deep)
    #expect(try await s.setNoise(.deep) == .confirmed)
    let packet=try #require(t.commands.last(where:{$0.command == 0x2B04}))
    #expect(packet.payload == [1,2,1,2])
    #expect(t.packets.allSatisfy { $0.first == 0x5A })
}
@Test @MainActor func malformedReadbackCannotConfirmEvenAnUnchangedRequestedValue() async throws {
    let t=BrandRadio(.edifier),s=DeviceSession(transport:t,name:"W820NB Plus",catalog:try ModelCatalog())
    defer { s.close() };try await s.open();await s.refresh()
    #expect(s.state.noise == .off)
    t.response={ frame in frame.command == 0xCC ? BrandFrame(0xCC,[]) : nil }
    do { _ = try await s.setNoise(.off);Issue.record("Malformed readback confirmed stale state") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
    #expect(s.state.noise == .off)
}
@Test @MainActor func vivoSetEchoCannotConfirmNoiseWithoutReadback() async throws {
    let t=BrandRadio(.vivo),s=DeviceSession(transport:t,name:"vivo TWS 4",catalog:try ModelCatalog())
    defer { s.close() };try await s.open();await s.refresh()
    t.response={ frame in
        if frame.command == 0x0130 { return BrandFrame(0x8130,frame.payload) }
        if frame.command == 0x0230 { return BrandFrame(0x8230,[0,1,4]) }
        return nil
    }
    let task=Task { try await s.setNoise(.transparency) }
    try await Task.sleep(for:.milliseconds(50))
    #expect(s.state.noise == .off)
    task.cancel()
    do { _ = try await task.value;Issue.record("Cancellation ignored") } catch { #expect(error is CancellationError) }
    #expect(s.state.noise == .off)
}
@Test @MainActor func staleCallbackAndQueuedOperationsCannotRestoreClosedBrandState() async throws {
    let t=BrandRadio(.huawei),s=DeviceSession(transport:t,name:"FreeBuds 6i",catalog:try ModelCatalog())
    try await s.open();let callback=t.onEvent
    s.close();callback?(.data(try BrandFrameCodec(family:.huawei).encode(BrandFrame(0x0108,[2,1,90]))))
    #expect(!s.ready && s.state.batteries.isEmpty)
    #expect(!s.canWrite(Command.setNoise))
}
@Test @MainActor func unsupportedOperationsNeverEmitPacketsInOtherBrands() async throws {
    let t=BrandRadio(.huawei),s=DeviceSession(transport:t,name:"FreeBuds 6i",catalog:try ModelCatalog())
    defer { s.close() };try await s.open();let before=t.packets.count
    do { _ = try await s.setBass(3);Issue.record("OPPO bass sent to Huawei") } catch { #expect(error as? ProtocolError == .unsupported) }
    do { _ = try await s.setGameSound(1);Issue.record("OPPO game sound sent to Huawei") } catch { #expect(error as? ProtocolError == .unsupported) }
    do { _ = try await s.query(Command.battery);Issue.record("Raw OPPO query sent to Huawei") } catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(t.packets.count == before)
}
@Test @MainActor func xiaomiAuthenticationAndBatteryUseSeparateRcspFields() async throws {
    let t=BrandRadio(.xiaomi),s=DeviceSession(transport:t,name:"Redmi Buds legacy",catalog:try ModelCatalog())
    defer { s.close() };try await s.open()
    #expect(s.ready && s.state.batteries[.left]?.percent == 50)
    let auth=try #require(t.commands.first(where:{$0.command == 0x51}))
    #expect(auth.kind == 4 && auth.sequence == 0)
    #expect(auth.payload == [3,1])
    #expect(t.packets.allSatisfy { $0.starts(with:[0xFE,0xDC,0xBA]) })
    #expect(!s.canWrite(Command.setNoise) && s.gameFeature == nil)
}
@Test @MainActor func modelOverrideCannotConvertExistingWireProtocol() async throws {
    let t=BrandRadio(.vivo),s=DeviceSession(transport:t,name:"vivo TWS 4",catalog:try ModelCatalog())
    defer { s.close() };try await s.open()
    s.setModelOverride("huawei:FreeBudsPro3")
    #expect(s.model?.family == .vivo)
    #expect(!s.canWrite(Command.setCustomEQ))
}

@Test @MainActor func clearingLegacyOverrideRestoresTheAutomaticProfile() throws {
    let catalog=try ModelCatalog()
    for name in ["Desktop headphones","FreeBuds Pro 3"] {
        let session=DeviceSession(transport:BrandRadio(.vivo),name:name,catalog:catalog,family:.vivo)
        let automatic=try #require(session.model?.id)
        let explicit=try #require(catalog.model(productID:nil,name:"vivo TWS 4"))
        session.setModelOverride(explicit.id)
        #expect(session.model?.id == explicit.id && automatic != explicit.id)
        session.setModelOverride(nil)
        #expect(session.model?.id == automatic)
        session.close()
    }
}

@Test @MainActor func completeHuaweiHostListsProtectThisMacAndConfirmTargetOnly() async throws {
    let t=BrandRadio(.huawei),local:[UInt8]=[1,2,3,4,5,6]
    let s=DeviceSession(transport:t,name:"FreeBuds Pro",catalog:try ModelCatalog(),localHostAddress:local)
    defer { s.close() };try await s.open()
    t.response={ frame in
        if frame.command == 0x2B31 { return BrandFrame(0x2B31,[2,1,1,3,1,0,4,6,1,2,3,4,5,6,5,1,1,9,3,77,97,99]) }
        if frame.command == 0x0108 { return BrandFrame(0x0108,[2,1,80]) }
        if frame.command == 0x2B2A { return BrandFrame(0x2B2A,[1,2,0,0]) }
        if frame.command == 0x2B11 || frame.command == 0x2B2F { return BrandFrame(frame.command,[1,1,1]) }
        return nil
    }
    await s.refresh()
    let host=try #require(s.state.hosts.first)
    #expect(host.current && host.address == local)
    #expect(!s.canOperateHost(.disconnect,host:host))
    #expect(!s.canOperateHost(.automatic))
    let before=t.packets.count
    do { _ = try await s.operateHost(.disconnect,host:host);Issue.record("Current Mac was disconnected") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(t.packets.count == before)
}
@Test @MainActor func closeCancelsPendingBrandReadAndClearsAllState() async throws {
    let t=BrandRadio(.huawei),s=DeviceSession(transport:t,name:"FreeBuds Studio",catalog:try ModelCatalog())
    try await s.open();t.ignore=true
    let task=Task { await s.refresh() }
    try await Task.sleep(for:.milliseconds(30));s.close();await task.value
    #expect(!s.ready && s.state.batteries.isEmpty && s.state.observedQueries.isEmpty)
}

private func huaweiHostFrame(count:UInt8,index:UInt8,device:UInt8,preferred:Bool=false) -> BrandFrame {
    BrandFrame(0x2B31,[2,1,count,3,1,index,4,6,0,0,0,0,0,device,5,1,1,7,1,preferred ? 1 : 0])
}

@MainActor private func waitForHostRows(_ received:() -> Bool) async throws {
    let clock=ContinuousClock(),deadline=clock.now.advanced(by:.seconds(5))
    while !received() {
        guard clock.now < deadline else { throw ProtocolError.timeout(0x2B31) }
        try await Task.sleep(for:.milliseconds(5))
    }
}

@Test @MainActor func huaweiHostSnapshotRequiresConsistentTotalsAndACompletedWrite() async throws {
    let radio=BrandRadio(.huawei)
    let session=DeviceSession(transport:radio,name:"FreeBuds Pro",catalog:try ModelCatalog())
    defer { radio.onHostQuery=nil;session.close() }
    try await session.open()

    var rowsReceived=false
    let (writePending,writeCompleted)=AsyncStream<Void>.makeStream()
    defer { writeCompleted.finish() }
    var updates=0,updatesBeforeHostRead=0
    session.onChange={ updates += 1 }
    radio.onHostQuery={
        updatesBeforeHostRead=updates
        let second=huaweiHostFrame(count:2,index:7,device:2,preferred:true)
        try radio.emit(second)
        try radio.emit(second)
        try radio.emit(huaweiHostFrame(count:2,index:0,device:1))
        #expect(updates == updatesBeforeHostRead)
        rowsReceived=true
        for await _ in writePending {}
    }
    let refresh=Task { await session.refresh() }
    try await waitForHostRows { rowsReceived }
    #expect(!session.state.observedQueries.contains(Command.hosts))
    #expect(session.state.hosts.isEmpty && session.state.priorityAddress == nil)
    writeCompleted.finish()
    await refresh.value
    #expect(updates == updatesBeforeHostRead + 1)
    let complete=session.state.hosts,priority=session.state.priorityAddress
    #expect(complete.map(\.address) == [[0,0,0,0,0,1],[0,0,0,0,0,2]])
    #expect(priority == [0,0,0,0,0,2])

    radio.onHostQuery={
        try radio.emit(huaweiHostFrame(count:3,index:0,device:3))
        try radio.emit(huaweiHostFrame(count:2,index:1,device:4))
    }
    await session.refresh()
    #expect(session.state.hosts == complete && session.state.priorityAddress == priority)

    // A complete-looking list can be contradicted before the write callback.
    for count:UInt8 in [1,2] {
        radio.onHostQuery={
            try radio.emit(huaweiHostFrame(count:1,index:0,device:3))
            try radio.emit(huaweiHostFrame(count:count,index:1,device:4))
        }
        await session.refresh()
        #expect(session.state.hosts == complete && session.state.priorityAddress == priority)
    }

    radio.onHostQuery={
        try radio.emit(BrandFrame(0x2B31,[1,0]))
        try radio.emit(BrandFrame(0x2B31,[2,1,0]))
    }
    await session.refresh()
    #expect(session.state.hosts.isEmpty && session.state.priorityAddress == nil)
    #expect(session.state.observedQueries.contains(Command.hosts))
}

@Test @MainActor func closingAnIncompleteHuaweiHostReadDiscardsLateRows() async throws {
    let radio=BrandRadio(.huawei)
    let session=DeviceSession(transport:radio,name:"FreeBuds Pro",catalog:try ModelCatalog())
    defer { radio.onHostQuery=nil;session.close() }
    try await session.open()
    var firstRow=false
    radio.onHostQuery={
        try radio.emit(huaweiHostFrame(count:2,index:0,device:1))
        firstRow=true
    }
    let refresh=Task { await session.refresh() }
    try await waitForHostRows { firstRow }
    let callback=radio.onEvent
    session.close()
    callback?(.data(try BrandFrameCodec(family:.huawei).encode(huaweiHostFrame(count:2,index:1,device:2))))
    await refresh.value
    #expect(!session.ready && session.state.hosts.isEmpty && session.state.priorityAddress == nil)
    #expect(!session.state.observedQueries.contains(Command.hosts))
}

@Test @MainActor func huaweiCustomEQRequiresCompleteFreshCustomField() async throws {
    let radio=BrandRadio(.huawei),s=DeviceSession(transport:radio,name:"FreeBuds Pro 3",catalog:try ModelCatalog())
    defer { s.close() };try await s.open();await s.refresh()
    #expect(!s.canWrite(Command.setCustomEQ))
    let row:[UInt8]=[100,10]+Array(repeating:0,count:10)+Array("Test".utf8)+Array(repeating:0,count:20)
    var custom:[UInt8]?=row
    radio.response={ frame in
        switch frame.command {
        case 0x0108:return BrandFrame(0x0108,[2,1,50])
        case 0x2B2A:return BrandFrame(0x2B2A,[1,2,0,0])
        case 0x2B4A:return BrandFrame(0x2B4A,[1,1,1,2,1,100]+(custom.map { [8,UInt8($0.count)]+$0 } ?? []))
        case 0x2B11,0x2B2F:return BrandFrame(frame.command,[1,1,1])
        case 0x2B6C:return BrandFrame(frame.command,[2,1,0])
        case 0x2B31:return BrandFrame(frame.command,[2,1,0])
        default:return nil
        }
    }
    await s.refresh()
    let entry=try #require(s.state.customEQ.first)
    #expect(s.canWrite(Command.setCustomEQ))
    #expect(try await s.saveEQ(entry) == .confirmed)
    var invalidGain=row;invalidGain[2]=61
    for malformed in [nil,Array(row.dropLast()),invalidGain] as [[UInt8]?] {
        custom=malformed
        do { _ = try await s.saveEQ(entry);Issue.record("Missing or damaged field confirmed cached EQ") }
        catch { #expect(error as? ProtocolError == .invalidPayload) }
        #expect(s.state.customEQ == [entry])
    }
    var renamed=entry
    let fullName=String(repeating:"声",count:8)
    renamed.name=fullName+"A"
    let before=radio.commands.count
    await #expect(throws:ProtocolError.unsupported) { try await s.saveEQ(renamed) }
    #expect(radio.commands.count == before)
    renamed.name=fullName
    custom=Array(row.prefix(12))+Array(fullName.utf8)
    #expect(try await s.saveEQ(renamed) == .confirmed)

    custom=[];await s.refresh()
    #expect(s.state.customEQ.isEmpty)
}

@Test @MainActor func crossFamilyOverrideIsIgnoredBeforeOpeningBrandSession() async throws {
    let radio=BrandRadio(.huawei),s=DeviceSession(transport:radio,name:"FreeBuds Pro 3",catalog:try ModelCatalog(),overrideID:"06EC10")
    defer { s.close() };try await s.open()
    #expect(s.model?.family == .huawei && s.model?.name.contains("Pro 3") == true)
    #expect(radio.packets.allSatisfy { $0.first == 0x5A })
}

@Test @MainActor func learnEdifierWithoutCatalogAndRestoreBothModes() async throws {
    let radio = BrandRadio(.edifier)
    var mode: UInt8 = 3
    radio.response = { frame in
        switch frame.command {
        case 0xD0: return BrandFrame(0xD0, [91])
        case 0xCC: return BrandFrame(0xCC, [mode])
        case 0xC1: mode = frame.payload[0]; return nil
        default: Issue.record("Unexpected Edifier command"); return nil
        }
    }
    var session = try DeviceSession(transport: radio, catalog: ModelCatalog(), service: .edifier, saved: nil)
    defer { session.close() }
    try await session.open()
    let link = try #require(session.local)
    #expect(session.state.batteries[.left]?.percent == 91 && session.model?.singleBattery == true)
    try await link.capture(.listening)
    mode = 2
    try await link.capture(.listening)
    #expect(radio.commands.allSatisfy { $0.command != 0xC1 })
    try await link.testNext()
    #expect(mode == 3 && session.state.noise == .transparency && link.profile.verified.isEmpty)
    try await link.testNext()
    #expect(mode == 2 && link.profile.verified[.listening] == [.mode(.transparency), .mode(.anc)])
    #expect(!session.canWrite(Command.setNoise))
    let saved = link.profile
    session.close()
    session = try DeviceSession(transport: radio, catalog: ModelCatalog(), service: .edifier, saved: saved)
    try await session.open()
    #expect(session.canWrite(Command.setNoise))
    await #expect(throws: ProtocolError.unsupported) { try await session.setNoise(.off) }
    #expect(try await session.setNoise(.transparency) == .confirmed)
}

@Test @MainActor func learnGAIA4SwitchRequiresSuccessAndFreshRecovery() async throws {
    let radio = BrandRadio(.vivo)
    var game: UInt8 = 0
    radio.response = { f in
        switch f.command {
        case 0x0300: return BrandFrame(0x8300, [0])
        case 0x0207: return BrandFrame(0x8207, [0, 60, 90, 20, 1])
        case 0x021C: return BrandFrame(0x821C, [0, 49])
        case 0x020D: return BrandFrame(0x820D, [0, 1])
        case 0x0230: return BrandFrame(0x8230, [0, 1, 4])
        case 0x0203: return BrandFrame(0x8203, [0, 1])
        case 0x0218: return BrandFrame(0x8218, [0, 6])
        case 0x0239: return BrandFrame(0x8239, [0, 0, 1])
        case 0x0251: return BrandFrame(0x8251, [0, game])
        case 0x0151: game = f.payload[0]; return nil
        default: Issue.record("Unexpected GAIA command"); return nil
        }
    }
    var session = try DeviceSession(transport: radio, catalog: ModelCatalog(), service: .gaia, saved: nil)
    defer { session.close() }
    try await session.open()
    let link = try #require(session.local)
    #expect(session.state.firmware == "1" && session.state.placement[.right] == 1)
    #expect(link.available == [.listening, .game, .wear, .spatial])
    #expect(session.gameFeature == nil && !session.canWrite(Command.setEQ))
    try await link.capture(.game)
    try await link.testNext()
    #expect(game == 1 && !session.canWrite(Command.setSwitch))
    try await link.testNext()
    let saved = link.profile
    session.close()
    session = try DeviceSession(transport: radio, catalog: ModelCatalog(), service: .gaia, saved: saved)
    try await session.open()
    #expect(game == 0 && session.gameFeature == FeatureDefinition("game", 6))
    #expect(!session.canSetFeature(FeatureDefinition("wear", 4)))
    #expect(try await session.setFeature(FeatureDefinition("game", 6), enabled: true) == .confirmed)
    #expect(game == 1)
}
