import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

// Each radio and session is isolated. Share the immutable model catalog so
// parallel fixtures do not repeatedly decode every model on the main actor.
private let xiaomiCatalog=Result { try ModelCatalog() }

@MainActor private final class XiaomiRadio:EarbudTransport {
    var onEvent:((TransportEvent) -> Void)?
    let label="Mock Xiaomi MMA"
    let profile:XiaomiProfile
    var codec=XiaomiFrameCodec()
    var active=false,applyWrites=true,corruptIdentity=false,corruptReadback=false,wrongTarget=false
    var corruptOtherGesture=false,wrongAuthentication=false,holdAuthentication=false
    var commands:[XiaomiFrame]=[]
    var config:[UInt16:[UInt8]]=[7:[0],4:[1],3:[0],47:[0],12:[0],29:[5],30:[0x18],9:[0,3],2:[4,8,1,1,2,3,2,3,2,3,0,6,99,200,201]]
    var deviceInfo:[UInt8]?
    var nextReadbacks:[UInt16:[[UInt8]]]=[:]
    var dropNextRead:Set<UInt16>=[]
    var ignoreAppReads=false
    var onSpatialWrite:((XiaomiFrame) throws -> Void)?
    var redmi4Mode:UInt8=1
    var dropWear=false
    var wear=true
    var batteryBytes:[UInt8]=[0xE4,90,255]
    init(_ profile:XiaomiProfile) {
        self.profile=profile
        // Default to the single-register 8 Pro. Mirror fixtures add 30 explicitly.
        if profile == .redmi8pro { config[30]=nil }
        // The verified Buds 4 Pro declares two-byte noise modes; the other
        // profiles keep the one-byte mode plus strength layout.
        config[11]=(profile.noiseWriteByConfig || profile == .redmi4pro) ? [1,0] : [1,19]
        var eq:[UInt8]=[1,10,6,6,1,0,10]
        for f in XiaomiProtocol.frequencies { eq += [UInt8(f >> 8),UInt8(truncatingIfNeeded:f),0] }
        config[55]=eq
    }
    func open() async throws { active=true }
    func close() { active=false }
    func emit(_ frame:XiaomiFrame) throws { onEvent?(.data(try XiaomiFrameCodec.encode(frame))) }
    func send(_ data:Data) async throws {
        guard active else { throw ProtocolError.disconnected }
        for frame in codec.feed(data) {
            commands.append(frame)
            if !frame.isRequest {
                if frame.opcode == 0x50 { try emit(XiaomiFrame(type:0xC0,opcode:0x51,sequence:202,payload:[1,0])) }
                continue
            }
            switch frame.opcode {
            case 0x50:
                if holdAuthentication { continue }
                let answer=wrongAuthentication ? Array(repeating:UInt8(0),count:16) : try XiaomiMMAAuth.response(Array(frame.payload.dropFirst()))
                try emit(frame.reply([1]+answer,type:frame.type & 7))
            case 0x51:
                try emit(frame.reply([1],type:frame.type & 7))
                try emit(XiaomiFrame(type:0xC0,opcode:0x50,sequence:201,payload:[1]+Array(repeating:7,count:16)))
            case 2:
                let pid=corruptIdentity ? UInt16(0xFFFF) : profile.productIDs.sorted().first ?? 0x50F8
                let vid:[UInt8]=profile == .redmi4pro ? [0x5A,0x4D] : [0x27,0x17]
                let payload:[UInt8]=[5,3]+vid+[UInt8(pid >> 8),UInt8(truncatingIfNeeded:pid),5,1,0x12,0x37,0x12,0x37,4,7]+batteryBytes
                try emit(frame.reply(deviceInfo ?? payload,type:wrongTarget ? 4 : frame.type & 7))
            case 9:
                if profile == .redmi4pro {
                    try emit(frame.reply([2,9,redmi4Mode]))
                    continue
                }
                if dropWear { continue }
                try emit(frame.reply([2,10,wear ? 0 : 1],type:frame.type & 7))
            case 0xF3:
                if ignoreAppReads && frame.type == 0xC4 { continue }
                guard frame.payload.count == 2 else { throw ProtocolError.invalidPayload }
                let id=UInt16(frame.payload[0]) << 8 | UInt16(frame.payload[1])
                if dropNextRead.remove(id) != nil { continue }
                let scripted=nextReadbacks[id]?.isEmpty == false ? nextReadbacks[id]?.removeFirst() : nil
                if let value=scripted ?? config[id] {
                    let payload=corruptReadback ? [UInt8(10),0,UInt8(truncatingIfNeeded:id),0] : try XiaomiProtocol.config(id,value)
                    try emit(frame.reply(payload,type:frame.type & 7))
                } else { try emit(frame.reply(type:frame.type & 7,status:9)) }
            case 8:
                if applyWrites,frame.payload.count == 3 {
                    if frame.payload[1] == 4 {
                        if profile == .redmi4pro { redmi4Mode=frame.payload[2] }
                        else { config[11]=[frame.payload[2],19] }
                        if profile == .redmi6lite { try emit(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:101,payload:XiaomiProtocol.config(11,config[11]!))) }
                    } else if frame.payload[1] == 6 { wear=frame.payload[2] == 0 }
                }
                try emit(frame.reply(type:frame.type & 7))
            case 0xF2:
                guard let records=XiaomiProtocol.records(frame.payload,idBytes:2) else { throw ProtocolError.invalidPayload }
                if records[29] != nil,let onSpatialWrite { try onSpatialWrite(frame);continue }
                if applyWrites {
                    for (id,value) in records {
                        if id == 2,!profile.writesWholeGestureTable,let old=config[2],var rows=XiaomiProtocol.gestures(old),value.count == 3,var pair=rows[value[0]] {
                            for i in 0..<2 where value[i+1] != 255 { pair[i]=value[i+1] }
                            if corruptOtherGesture { pair[1] &+= 1 }
                            rows[value[0]]=pair
                            config[id]=rows.sorted { $0.key < $1.key }.flatMap { [$0.key]+$0.value }
                        } else if id == 55 {
                            var reply=value;reply[2]=6;reply[3]=6;config[id]=reply
                        } else if id == 29,profile == .redmi8pro,config[30] != nil,frame.type == 0xC4 {
                            // 29 stays unchanged even after a successful write.
                            config[30]=value
                        } else { config[id]=value }
                        // 0x001D is the write mirror of the readable 0x001E.
                        if id == 29,profile == .buds4pro { config[30]=value }
                    }
                }
                try emit(frame.reply(type:frame.type & 7))
            default:throw ProtocolError.unsupported
            }
        }
    }
}

@Test @MainActor func xiaomiExplicitProfileRoutesToNewSessionAndUsesCapturedState() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=DeviceSession(transport:radio,name:"REDMI Buds 8 Pro",catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.initialize()
    #expect(session.model?.id == "xiaomi:redmi8pro" && session.ready)
    #expect(session.state.firmware == "1.2.3.7" && session.state.batteries[.left]?.charging == true)
    #expect(session.state.batteries[.enclosure] == nil)
    #expect(session.state.noise == .anc && session.canWrite(Command.setNoise))
    #expect(radio.commands.filter(\.isRequest).allSatisfy {
        $0.type == 0xC0 || ($0.type == 0xC4 && $0.opcode == 0xF3 && [[0,30],[0,29]].contains($0.payload))
    })
    #expect(!radio.commands.contains { $0.opcode == 0x50 })
    #expect(try await session.setNoise(.transparency) == .confirmed)
    #expect(radio.commands.contains { $0.type == 0xC0 && $0.opcode == 0xF2 && $0.payload == [4,0,11,2,0] })
    #expect(session.state.noise == .transparency)
    #expect(try await session.setNoise(.anc) == .confirmed)
    #expect(radio.config[11] == [1,19])
}

@Test @MainActor func redmi8ProResumesOnFreshLinkWithModeNotifications() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    let stale=radio.onEvent
    radio.onEvent?(.closed(nil))
    #expect(!session.ready && session.state.firmware == nil)
    try await session.open()
    await session.refresh()
    // The Windows redmi_buds_control capture includes off with the previous ANC level.
    try radio.emit(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:1,payload:[4,0,11,0,0x13]))
    #expect(session.ready && session.state.noise == .off)
    stale?(.closed(nil))
    try radio.emit(XiaomiFrame(type:0xC7,opcode:0x0E,sequence:2,payload:[2,4,2]))
    #expect(session.ready && session.state.noise == .transparency)
    radio.nextReadbacks[11]=[[2,1],[0,0x13]]
    #expect(try await session.setNoise(.off) == .confirmed)
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.map(\.payload) == [[4,0,11,0,0]])
    #expect(try await session.setNoise(.anc) == .confirmed)
    #expect(radio.config[11] == [1,0x13])
}

@Test @MainActor func redmi8ProFirmwareUsesValidDeviceInfoSidesAndClearsPlaceholders() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    #expect(session.state.firmware == "1.2.3.7")
    let cases:[([UInt8],String?)]=[
        ([0,0,0,0],nil), ([0,0,0x12,0x37],"1.2.3.7"), ([0x12,0x36,0xff,0xff],"1.2.3.6"),
        ([0x12,0x36,0x12,0x37],"1.2.3.6 / 1.2.3.7"), ([0,0],nil), ([0x32,0x26],"3.2.2.6"),
        ([0xff,0xff],nil), ([0x12],nil), ([],nil)
    ]
    for (bytes,expected) in cases {
        let version:[UInt8]=bytes.isEmpty ? [] : [UInt8(bytes.count+1),1]+bytes
        radio.deviceInfo=[5,3,0x27,0x17,0x50,0xe5]+version+[4,7,83,92,255]
        await session.refresh()
        #expect(session.state.firmware == expected)
        #expect(session.state.observedQueries.contains(Command.firmware) == (expected != nil))
        #expect(session.ready && session.state.batteries[.left]?.percent == 83)
    }
    #expect(radio.commands.filter { $0.opcode == 2 }.count == cases.count+1)
}

@Test(arguments:XiaomiProfile.allCases.filter { !$0.systemBatteryOnly }) @MainActor
func xiaomiEachPrivateProfileUsesItsOwnIdentityAndCapabilities(_ profile:XiaomiProfile) async throws {
    let radio=XiaomiRadio(profile),session=DeviceSession(transport:radio,name:profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.initialize()
    #expect(session.model?.id == profile.modelID && session.ready)
    #expect(radio.commands.contains { $0.opcode == 0x50 } == profile.requiresAuthentication)
    #expect(session.state.batteries[.left]?.percent == 100)
    if !profile.controls {
        #expect(!session.canWrite(Command.setNoise) && !session.canWrite(Command.setEQ))
        #expect(radio.commands.allSatisfy { $0.opcode == 2 })
    } else if session.model?.noiseOptions.isEmpty == false {
        #expect(try await session.setNoise(.transparency) == .confirmed)
    }
}

@Test @MainActor func xiaomiBuds4ProReadsBatteryMaskAndLeavesZeroLevelsUnknown() async throws {
    let radio=XiaomiRadio(.buds4pro),session=DeviceSession(transport:radio,name:XiaomiProfile.buds4pro.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.initialize()
    #expect(session.ready && session.model?.id == "xiaomi:buds4pro")
    // The verified firmware needs no 50/51 authentication and answers the
    // battery-only DeviceInfo mask.
    #expect(!radio.commands.contains { $0.opcode == 0x50 })
    #expect(radio.commands.first { $0.isRequest && $0.opcode == 2 }?.payload == [0,0,0,0x80])
    #expect(session.state.batteries[.left]?.percent == 100 && session.state.batteries[.left]?.charging == true)
    #expect(session.state.batteries[.right]?.percent == 90 && session.state.batteries[.right]?.charging == false)
    #expect(session.state.batteries[.enclosure] == nil)
    // A zero level is "no reading" on this firmware, never 0%.
    radio.batteryBytes=[0,0,0x5B]
    await session.refresh()
    #expect(session.state.batteries[.left] == nil && session.state.batteries[.right] == nil)
    #expect(session.state.batteries[.enclosure]?.percent == 91)
}

@Test @MainActor func xiaomiBuds4ProNoiseDepthIsWrittenThroughConfigEleven() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:XiaomiProfile.buds4pro.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    #expect(session.state.noise == .anc)
    #expect(session.model?.noiseOptions.contains { $0.mode == .deep } == true)
    #expect(try await session.setNoise(.deep) == .confirmed)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [4,0,11,1,3] })
    #expect(session.state.noise == .deep)
    #expect(try await session.setNoise(.light) == .confirmed)
    #expect(session.state.noise == .light)
    // The two-byte config notification carries the level and is applied ...
    radio.onEvent?(.data(try XiaomiFrameCodec.encode(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:7,payload:[4,0,11,2,0]))))
    #expect(session.state.noise == .transparency)
    // ... but a one-byte 0x0E mode notification cannot, so it is ignored.
    radio.onEvent?(.data(try XiaomiFrameCodec.encode(XiaomiFrame(type:0xC7,opcode:0x0E,sequence:8,payload:[2,4,1]))))
    #expect(session.state.noise == .transparency)
}

@Test @MainActor func xiaomiBuds4ProBatteryOnlyReplyMayOmitIdentityButCannotContradictIt() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    let battery:[UInt8]=[4,7,85,90,255]
    radio.deviceInfo=battery
    defer { session.close() };try await session.open();await session.refresh()
    #expect(session.ready && session.state.productID == nil && session.state.batteries[.left]?.percent == 85)
    radio.deviceInfo=[5,3,0x27,0x17,0x50,0x3B]+battery
    await session.refresh()
    #expect(session.ready && session.state.productID == "2717:503B")
    radio.deviceInfo=[5,3,0x27,0x17,0x50,0xAD]+battery
    let count=radio.commands.count
    await session.refresh()
    #expect(!session.ready && !session.canStopFinding && !radio.active)
    #expect(radio.commands.dropFirst(count).map(\.opcode) == [2])
}

@Test @MainActor func xiaomiBuds4ProRejectsMalformedOrMismatchedIdentityBeforeSettings() async throws {
    let catalog=try xiaomiCatalog.get()
    let cases:[([UInt8],ProtocolError)]=[
        ([4,3,0x27,0x17,0x50],.invalidPayload),
        ([5,3,0x12,0x34,0x50,0x35],.unsupported),
        ([5,3,0x27,0x17,0x50,0xAD],.unsupported)
    ]
    for (identity,expected) in cases {
        let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:catalog)
        radio.deviceInfo=identity+[4,7,85,90,255]
        do { try await session.open();Issue.record("Invalid identity allowed controls") }
        catch { #expect(error as? ProtocolError == expected) }
        #expect(!session.ready && !session.canStopFinding && !radio.active)
        #expect(radio.commands.map(\.opcode) == [2])
    }
}

@Test @MainActor func xiaomiBuds4ProGestureWriteSendsTheWholeTableAndKeepsUnknownRows() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:XiaomiProfile.buds4pro.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    let entry=try #require(session.state.gestures.first { $0.side == 1 && $0.gesture == 2 })
    #expect(session.gestureActions(entry).contains(1))
    radio.config[2]=[4,8,1,1,2,255,2,3,2,3,0,6,99,200,201]
    #expect(try await session.setGesture(entry,action:1) == .confirmed)
    let write=try #require(radio.commands.first { $0.opcode == 0xF2 && $0.payload.starts(with:[17,0,2]) })
    // Common gesture 2 (double press) is wire type 1, so that row carries the
    // change and the rest of the table is sent back unchanged.
    #expect(write.payload == [17,0,2,1,1,255,2,3,2,3,0,6,4,8,1,99,200,201])
    #expect(radio.config[2] == [1,1,255,2,3,2,3,0,6,4,8,1,99,200,201])
    // A row whose action is not in the vocabulary still round-trips.
    #expect(XiaomiProtocol.gestures(radio.config[2]!)?[99] == [200,201])
}

@Test @MainActor func xiaomiBuds4ProNeverReplacesGesturesFromAPartialTable() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    let entry=try #require(session.state.gestures.first { $0.side == 1 && $0.gesture == 2 })
    let partial:[UInt8]=[1,2,3]
    try radio.emit(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:20,payload:XiaomiProtocol.config(2,partial)))
    radio.nextReadbacks[2]=[partial,partial]
    do { _ = try await session.setGesture(entry,action:1);Issue.record("Wrote a partial gesture table") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
    await session.refresh()
    #expect(!session.canWrite(Command.setGestures) && !radio.commands.contains { $0.opcode == 0xF2 })
    await session.refresh()
    #expect(session.canWrite(Command.setGestures))
}

@Test @MainActor func xiaomiBuds4ProSpatialMirrorRetriesOnlyTheRead() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    let spatial=try #require(session.availableFeatures.first { $0.key == "spatialSound" })
    // Fresh preflight, one stale mirror after the write, then the actual updated byte.
    radio.nextReadbacks[30]=[[0x98],[0x98]]
    let count=radio.commands.count
    #expect(try await session.setFeature(spatial,enabled:true) == .confirmed)
    let sent=radio.commands.dropFirst(count)
    #expect(sent.map(\.opcode) == [0xF3,0xF2,0xF3,0xF3])
    #expect(sent.filter { $0.opcode == 0xF3 }.allSatisfy { $0.payload == [0,30] })
    #expect(radio.config[30] == [0x99])
}

@Test @MainActor func xiaomiBuds4ProAutoAnswerSpatialAndFindNeedFreshReadback() async throws {
    let radio=XiaomiRadio(.buds4pro),session=DeviceSession(transport:radio,name:XiaomiProfile.buds4pro.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.initialize()
    #expect(session.availableFeatures.contains { $0.key == "dual" })
    let autoAnswer=try #require(session.availableFeatures.first { $0.key == "autoAnswer" })
    let spatial=try #require(session.availableFeatures.first { $0.key == "spatialSound" })
    #expect(session.state.switches[0x12] == false && session.state.switches[0x1B] == false)
    #expect(session.canSetFeature(autoAnswer) && session.canSetFeature(spatial))
    #expect(try await session.setFeature(autoAnswer,enabled:true) == .confirmed)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [3,0,3,1] })
    #expect(session.state.switches[0x12] == true)
    #expect(try await session.setFeature(spatial,enabled:true) == .confirmed)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [3,0,29,0x19] })
    #expect(session.state.switches[0x1B] == true)
    #expect(try await session.find(true) == .confirmed)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [4,0,9,1,3] })
    #expect(try await session.find(false) == .confirmed)
    radio.corruptReadback=true
    do { _ = try await session.find(false);Issue.record("Find confirmed without a fresh readback") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
}

@Test(arguments:[false,true]) @MainActor
func xiaomiBuds4ProCanStopAfterLostOrInvalidFindReadback(_ timeout:Bool) async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.1)
    try await session.open()
    #expect(!session.canStopFinding && !session.canWrite(Command.find))
    await session.refresh()
    if timeout { radio.dropNextRead=[9] }
    else { radio.nextReadbacks[9]=[[1,255]] }
    do { _ = try await session.find(true);Issue.record("Unverified find was confirmed") }
    catch { #expect(error as? ProtocolError == (timeout ? .timeout(0) : .invalidPayload)) }
    #expect(radio.config[9] == [1,3] && session.ready && session.canStopFinding && !session.canWrite(Command.find))
    radio.config[12]=[8]
    let count=radio.commands.count
    #expect(try await session.find(false) == .confirmed)
    #expect(radio.commands.dropFirst(count).map(\.payload) == [[4,0,9,0,3],[0,9]])
    session.close()
    #expect(!session.canStopFinding)
}

@Test @MainActor func xiaomiBuds4ProFindChecksFreshWearAndBothTargets() async throws {
    let radio=XiaomiRadio(.buds4pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    radio.config[12]=[4]
    do { _ = try await session.find(true);Issue.record("Started find with the right ear worn") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(!radio.commands.contains { $0.opcode == 0xF2 })
    radio.config[12]=[0]
    radio.nextReadbacks[9]=Array(repeating:[1,1],count:3)
    do { _ = try await session.find(true);Issue.record("Only one ear confirmed a two-ear request") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    radio.nextReadbacks[9]=Array(repeating:[0,2],count:3)
    do { _ = try await session.find(false);Issue.record("A partial stop was confirmed") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    radio.nextReadbacks[9]=[[0,0]]
    #expect(try await session.find(false) == .confirmed)
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.count == 3)
}

@Test @MainActor func xiaomiOptionalTimeoutCanRecoverWithoutReopeningTheSession() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.1)
    defer { session.close() };try await session.open()
    radio.dropNextRead=[4];radio.dropWear=true
    await session.refresh()
    #expect(session.ready && !session.availableFeatures.contains { $0.key == "dual" || $0.key == "wear" })
    radio.dropWear=false
    await session.refresh(automatic:true)
    #expect(!session.availableFeatures.contains { $0.key == "dual" || $0.key == "wear" })
    await session.refresh()
    #expect(session.availableFeatures.contains { $0.key == "dual" })
    #expect(session.availableFeatures.contains { $0.key == "wear" })
    let reads=radio.commands.filter { $0.opcode == 0xF3 && $0.payload == [0,4] }
    #expect(reads.count == 2 && Set(reads.map(\.sequence)).count == 2)
}

@Test @MainActor func xiaomiGenericACKOrMalformedReadCannotConfirmNoiseWrite() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.1)
    defer { session.close() };try await session.open();await session.refresh()
    radio.applyWrites=false
    do { _ = try await session.setNoise(.transparency);Issue.record("Generic ACK confirmed a setting") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    #expect(session.state.noise == .anc)
    radio.corruptReadback=true
    do { _ = try await session.setNoise(.anc);Issue.record("Malformed fresh read confirmed cached state") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
    #expect(!session.canWrite(Command.setNoise))
}

@Test @MainActor func xiaomiWrongProductCannotEnableAnyControlOrQuerySettings() async throws {
    let radio=XiaomiRadio(.redmi8pro);radio.corruptIdentity=true
    let session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    do { try await session.open();Issue.record("Wrong product accepted") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(!session.ready && session.state.batteries.isEmpty)
    #expect(radio.commands.map(\.opcode) == [2])
}

@Test @MainActor func xiaomiWrongEndpointRoleCannotSatisfyDeviceIdentity() async throws {
    let radio=XiaomiRadio(.redmi8pro);radio.wrongTarget=true
    let session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.1)
    do { try await session.open();Issue.record("Wrong response endpoint accepted") } catch {}
    #expect(!session.ready && session.state.batteries.isEmpty && !radio.active)
}

@Test @MainActor func xiaomiNonANCModelNeverProbesOrSendsNoiseCommands() async throws {
    let radio=XiaomiRadio(.redmi8active),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    #expect(session.ready && !session.canWrite(Command.setNoise) && session.state.noise == nil)
    let count=radio.commands.count
    do { _ = try await session.setNoise(.anc);Issue.record("ANC enabled on Active model") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(radio.commands.count == count)
    #expect(!radio.commands.contains { $0.opcode == 0xF3 && $0.payload == [0,11] })
}

@Test @MainActor func xiaomiSixPlayCompletesMutualAuthBeforeNormalControlAndLatencyReadback() async throws {
    let radio=XiaomiRadio(.redmi6play),session=DeviceSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.initialize()
    #expect(session.ready && session.gameFeature == FeatureDefinition("game",6))
    let authIndex=try #require(radio.commands.firstIndex { !$0.isRequest && $0.opcode == 0x51 })
    let infoIndex=try #require(radio.commands.firstIndex { $0.isRequest && $0.opcode == 2 })
    #expect(authIndex < infoIndex)
    #expect(try await session.setFeature(FeatureDefinition("game",6),enabled:true) == .confirmed)
    #expect(session.state.switches[6] == true)
    #expect(!session.canWrite(Command.setNoise))
    #expect(try await session.setEQ(5) == .confirmed && session.state.eq == 5)
}

@Test @MainActor func xiaomiAuthenticationFailureNeverFallsBackToUnauthenticatedControl() async throws {
    let radio=XiaomiRadio(.redmi6play);radio.wrongAuthentication=true
    let session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.1,authTimeout:0.1)
    do { try await session.open();Issue.record("Bad authentication accepted") } catch {}
    #expect(!session.ready && !radio.active && session.state.batteries.isEmpty)
    #expect(radio.commands.allSatisfy { [UInt8(0x50),0x51].contains($0.opcode) })
}

@Test @MainActor func xiaomiSixLiteUsesFreshNoiseNotificationInsteadOfUnsupportedQuery() async throws {
    let radio=XiaomiRadio(.redmi6lite),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open()
    #expect(try await session.setNoise(.transparency) == .confirmed)
    #expect(session.state.noise == .transparency)
    #expect(!radio.commands.contains { $0.opcode == 0x50 || $0.opcode == 9 })
    #expect(radio.commands.contains { !$0.isRequest && $0.opcode == 0xF4 })
}

@Test @MainActor func xiaomiGestureWritePreservesOtherEarAndUnknownRecords() async throws {
    let radio=XiaomiRadio(.redmi6play),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    let entry=try #require(session.state.gestures.first { $0.side == 1 && $0.gesture == 1 })
    #expect(session.gestureActions(entry).contains(6))
    #expect(try await session.setGesture(entry,action:6) == .confirmed)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [5,0,2,4,3,255] })
    #expect(XiaomiProtocol.gestures(radio.config[2]!)?[99] == [200,201])
    radio.corruptOtherGesture=true
    do { _ = try await session.setGesture(entry,action:5);Issue.record("Opposite ear changed but write was confirmed") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
}

@Test @MainActor func xiaomiSpatialWritePreservesPreferenceBitsAndCustomEQNeedsSelectedPreset() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open();await session.refresh()
    #expect(try await session.setSpatial(2) == .confirmed && radio.config[29] == [13])
    #expect(!session.canWrite(Command.setCustomEQ))
    #expect(try await session.setEQ(10) == .confirmed)
    var entry=try #require(session.state.customEQ.first);entry.gains[0] = -6
    #expect(try await session.saveEQ(entry) == .confirmed)
    #expect(session.state.customEQ.first?.gains.first == -6)
}

@Test @MainActor func redmi8ProReadsMirrorAndWritesOnceWithTheAppTarget() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    radio.config[29]=[0];radio.config[30]=[0]
    defer { session.close() }
    try await session.open();await session.refresh()
    #expect(session.state.spatial == 0 && !session.availableFeatures.contains { $0.switchID == 0x1B })
    #expect(!radio.commands.contains { $0.opcode == 0xF3 && $0.payload == [0,29] })
    for (mode,byte):(UInt8,UInt8) in [(1,3),(2,0x0B),(0,2),(1,3)] {
        let start=radio.commands.count
        #expect(try await session.setSpatial(mode) == .confirmed)
        let sent=radio.commands.dropFirst(start).filter(\.isRequest)
        #expect(sent.allSatisfy { $0.type == 0xC4 })
        #expect(sent.map(\.opcode) == [0xF3,0xF2,0xF3])
        #expect(sent.map(\.payload) == [[0,30],[3,0,29,byte],[0,30]])
        if mode == 1 {
            // Compare to the 8 Pro app's published fixed-mode vector, except for the session sequence.
            let frame=try #require(sent.first { $0.opcode == 0xF2 })
            #expect(try XiaomiFrameCodec.encode(frame) == Data([0xFE,0xDC,0xBA,0xC4,0xF2,0,5,frame.sequence,3,0,29,3,0xEF]))
        }
        #expect(radio.config[29] == [0] && session.state.spatial == mode)
    }
    // An echo on the write register cannot override the current mirror.
    try radio.emit(XiaomiFrame(type:0xC4,opcode:0xF4,sequence:66,payload:[3,0,29,0]))
    #expect(session.state.spatial == 1)
    try radio.emit(XiaomiFrame(type:0xC4,opcode:0xF4,sequence:67,payload:[3,0,30,0x1B]))
    #expect(session.state.spatial == 2)
    radio.config[30]=[0x16]
    #expect(try await session.setSpatial(1) == .confirmed)
    #expect(radio.config[30] == [0x17])
    #expect(radio.commands.contains { !$0.isRequest && $0.type == 4 && $0.opcode == 0xF4 && $0.sequence == 67 })
}

@Test @MainActor func redmi8ProWaitsForMatchedWriteStatusBeforeReading() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    radio.config[30]=[2]
    defer { session.close() }
    try await session.open();await session.refresh()
    var pending:XiaomiFrame?
    radio.onSpatialWrite={ frame in
        pending=frame
        try radio.emit(frame.reply(type:0,status:12))
        try radio.emit(XiaomiFrame(type:4,opcode:0xF2,sequence:frame.sequence &+ 1,status:13))
        try radio.emit(XiaomiFrame(type:4,opcode:0xF3,sequence:frame.sequence,status:14))
    }
    let write=Task { try await session.setSpatial(1) }
    defer { write.cancel();radio.onSpatialWrite=nil }
    for _ in 0..<100 where pending == nil { try await Task.sleep(for:.milliseconds(2)) }
    let frame=try #require(pending)
    try await Task.sleep(for:.milliseconds(20))
    #expect(radio.commands.last == frame)
    try radio.emit(frame.reply(status:9))
    await #expect(throws:ProtocolError.rejected(9)) { try await write.value }
    #expect(radio.commands.last == frame && session.ready && session.state.spatial == 0)
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.count == 1)
}

@Test @MainActor func redmi8ProMissingACKNeedsNewReadAndCannotCloseControlChannel() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.08)
    var diagnostics:[String]=[]
    session.onDiagnostic={ diagnostics.append($0) }
    radio.config[30]=[2]
    defer { session.close();radio.onSpatialWrite=nil }
    try await session.open();await session.refresh()
    radio.onSpatialWrite={ _ in radio.config[30]=[3];radio.dropNextRead.insert(30) }
    #expect(try await session.setSpatial(1) == .confirmed)
    #expect(session.ready && session.state.spatial == 1)
    #expect(diagnostics.contains("Redmi spatial write acknowledgement missing"))
    #expect(diagnostics.contains("Redmi spatial read timed out"))
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.count == 1)
    #expect(try await session.setNoise(.transparency) == .confirmed)
}

@Test @MainActor func redmi8ProLateWriteReplyCannotContinueOnNewConnection() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    radio.config[30]=[2]
    defer { session.close() }
    try await session.open();await session.refresh()
    let stale=try #require(radio.onEvent)
    var pending:XiaomiFrame?
    radio.onSpatialWrite={ pending=$0 }
    let write=Task { try await session.setSpatial(1) }
    defer { write.cancel() }
    for _ in 0..<100 where pending == nil { try await Task.sleep(for:.milliseconds(2)) }
    let frame=try #require(pending)
    session.close()
    try await session.open();await session.refresh()
    let count=radio.commands.count
    stale(.data(try XiaomiFrameCodec.encode(frame.reply())))
    await #expect(throws:ProtocolError.disconnected) { try await write.value }
    #expect(session.ready && session.state.spatial == 0 && radio.commands.count == count)
    #expect(session.canWrite(Command.setSpatial))
}

@Test @MainActor func redmi8ProStaleWriteEchoAndMatchingACKCannotMaskDisabledMirror() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    radio.config[30]=[2];radio.config[29]=[3]
    defer { session.close();radio.onSpatialWrite=nil }
    try await session.open();await session.refresh()
    radio.onSpatialWrite={ frame in
        try radio.emit(frame.reply())
        try radio.emit(XiaomiFrame(type:0xC4,opcode:0xF4,sequence:7,payload:[3,0,30,3]))
    }
    let start=radio.commands.count
    await #expect(throws:ProtocolError.readbackMismatch) { try await session.setSpatial(1) }
    let requests=radio.commands.dropFirst(start).filter(\.isRequest)
    #expect(requests.map(\.payload) == [[0,30],[3,0,29,3],[0,30],[0,30],[0,30]])
    #expect(session.ready && session.state.spatial == 0)
}

@Test @MainActor func redmi8ProLegacyPathIsProbedReadOnlyAndResetsOnReopen() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get(),timeout:0.08)
    radio.ignoreAppReads=true;radio.config[29]=[0]
    defer { session.close() }
    try await session.open();await session.refresh()
    #expect(!radio.commands.contains { $0.opcode == 0xF2 })
    #expect(radio.commands.filter { $0.type == 0xC4 }.map(\.payload) == [[0,30],[0,29]])
    let start=radio.commands.count
    #expect(try await session.setSpatial(1) == .confirmed)
    #expect(radio.commands.dropFirst(start).allSatisfy { $0.type == 0xC0 })
    #expect(radio.config[29] == [1])
    session.close()
    radio.ignoreAppReads=false;radio.config[30]=[2]
    try await session.open();await session.refresh()
    #expect(session.state.spatial == 0)
    #expect(try await session.setSpatial(2) == .confirmed && radio.config[30] == [11])
}

@Test @MainActor func redmi8ProConfirmsSpatialModeAcrossPreferenceAndSurroundChanges() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=DeviceSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    var diagnostics:[String]=[]
    session.onDiagnostic={ diagnostics.append($0) }
    defer { session.close() }
    try await session.open()
    await session.initialize()
    let cases:[(UInt8,UInt8,UInt8,UInt8)]=[
        // Before, UI mode, expected write, actual read. Allow firmware to revise preferences.
        (0,1,1,0x11), (0x16,2,0x1F,9), (5,0,4,2), (4,1,5,1)
    ]
    for (before,mode,sent,actual) in cases {
        radio.nextReadbacks[29]=[[before],[actual],[actual],[actual]]
        let start=radio.commands.count
        #expect(try await session.setSpatial(mode) == .confirmed)
        #expect(session.state.spatial == mode)
        let requests=radio.commands.dropFirst(start).filter(\.isRequest)
        #expect(requests.allSatisfy { $0.type == 0xC4 })
        #expect(requests.map(\.opcode) == [0xF3,0xF2,0xF3])
        #expect(requests.map(\.payload) == [[0,29],[3,0,29,sent],[0,29]])
    }
    #expect(diagnostics.first == "Redmi DeviceInfo firmware reported")
    #expect(diagnostics.contains("Redmi spatial requested 2, enabled true, tracking true, preferences changed true"))
    #expect(diagnostics.filter { $0 == "Redmi spatial write acknowledged" }.count == cases.count)
    #expect(diagnostics.filter { $0.hasPrefix("Redmi spatial requested") }.count == cases.count)
}

@Test @MainActor func redmi8ProDoesNotRetryAPendingSpatialReadOnANewConnection() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    await session.refresh()
    radio.nextReadbacks[29]=[[0],[0]]
    var readBack=false
    session.onDiagnostic={ line in readBack=line.hasPrefix("Redmi spatial requested") }
    let pending=Task { try await session.setSpatial(2) }
    defer { pending.cancel() }
    for _ in 0..<100 where !readBack { try await Task.sleep(for:.milliseconds(5)) }
    try #require(readBack)
    session.close()
    try await session.open()
    let count=radio.commands.count
    await #expect(throws:ProtocolError.disconnected) { try await pending.value }
    #expect(session.ready && radio.commands.count == count)
}

@Test @MainActor func redmi8ProSpatialRequiresFreshMatchingModeAndSingleValidByte() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    await session.refresh()
    radio.nextReadbacks[29]=[[0],[0],[0],[0x19]]
    #expect(try await session.setSpatial(2) == .confirmed)
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.count == 1)
    for wrong:UInt8 in [0,1] {
        radio.nextReadbacks[29]=[[0],[wrong],[wrong],[wrong]]
        await #expect(throws:ProtocolError.readbackMismatch) { try await session.setSpatial(2) }
    }
    for invalid:[UInt8] in [[0x29],[0x89],[9,0],[]] {
        await session.refresh()
        radio.nextReadbacks[29]=[[0],invalid]
        await #expect(throws:ProtocolError.invalidPayload) { try await session.setSpatial(2) }
        #expect(!session.canWrite(Command.setSpatial))
    }
}

@Test @MainActor func redmi8ProSpatialRulesDoNotLoosenOtherModels() async throws {
    let radio=XiaomiRadio(.redmi6pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    await session.refresh()
    radio.nextReadbacks[29]=[[5],[9],[9],[9]]
    await #expect(throws:ProtocolError.readbackMismatch) { try await session.setSpatial(2) }
    radio.nextReadbacks[29]=[[0],[0x11]]
    await #expect(throws:ProtocolError.invalidPayload) { try await session.setSpatial(1) }
}

@Test @MainActor func xiaomiFindRequiresFreshOutOfEarStatusAndCloseRejectsStaleNotifications() async throws {
    let radio=XiaomiRadio(.redmi8pro),session=XiaomiSession(transport:radio,name:radio.profile.name,catalog:try xiaomiCatalog.get())
    try await session.open();await session.refresh();radio.config[12]=[8]
    do { _ = try await session.find(true);Issue.record("Find sound sent while worn") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(!radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [4,0,9,1,3] })
    radio.corruptReadback=true
    do { _ = try await session.find(true);Issue.record("Find started without valid fresh wear state") }
    catch { #expect(error as? ProtocolError == .invalidPayload) }
    #expect(session.canWrite(Command.find))
    #expect(try await session.find(false) == .sent)
    #expect(radio.commands.contains { $0.opcode == 0xF2 && $0.payload == [4,0,9,0,3] })
    let callback=radio.onEvent;session.close()
    callback?(.data(try XiaomiFrameCodec.encode(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:1,payload:[4,0,11,2,0]))))
    #expect(!session.ready && session.state.batteries.isEmpty && session.state.noise == nil)
}

@MainActor private final class XiaomiBatteryRadio:SystemBatterySource {
    let label="Mock system battery"
    var onEvent:((TransportEvent) -> Void)?
    var active=false,frames=0
    var value=SystemBatterySnapshot(batteries:[.left:BatteryReading(percent:65)],aggregate:true)
    func open() async throws { active=true }
    func close() { active=false }
    func send(_ bytes:Data) async throws { frames+=1;throw ProtocolError.unsupported }
    func snapshot() async throws -> SystemBatterySnapshot { value }
}

@Test @MainActor func xiaomiSystemBatteryProfilesNeverOpenMMAOrExposeSettings() async throws {
    let radio=XiaomiBatteryRadio(),session=DeviceSession(transport:radio,name:XiaomiProfile.basicS.name,catalog:try xiaomiCatalog.get())
    defer { session.close() };try await session.open()
    #expect(session.ready && session.model?.id == "xiaomi:basicS" && session.model?.singleBattery == true)
    #expect(session.state.batteries[.left]?.percent == 65 && session.state.batteries[.right] == nil)
    #expect(!session.canWrite(Command.setNoise) && !session.canWrite(Command.setSwitch))
    radio.value=SystemBatterySnapshot(batteries:[:],aggregate:true);await session.refresh()
    #expect(session.state.batteries.isEmpty && radio.frames == 0)
}

@Test @MainActor func redmi4ProUsesLiveModeAndStoredStrengthIndependently() async throws {
    let radio=XiaomiRadio(.redmi4pro)
    radio.deviceInfo=[5,3,0x5A,0x4D,0xEA,0x0F,3,1,0x20,0x22,4,7,0xD3,70,65]
    radio.redmi4Mode=0
    radio.config[11]=[1,3]
    let session=DeviceSession(transport:radio,name:"REDMI Buds 4 Pro",catalog:try xiaomiCatalog.get())
    defer { session.close() }
    try await session.open()
    #expect(session.state.productID == "5A4D:EA0F" && session.state.firmware == "2.0.2.2")
    #expect(session.state.batteries[.left]?.percent == 83 && session.state.batteries[.enclosure]?.percent == 65)
    #expect(session.state.noise == .off)
    try radio.emit(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:81,payload:[4,0,11,1,3]))
    #expect(session.state.noise == .off)
    for mode in [NoiseMode.adaptive,.light,.medium,.deep,.transparency,.off] {
        #expect(try await session.setNoise(mode) == .confirmed)
        #expect(session.state.noise == mode)
    }
    #expect(radio.commands.filter { $0.opcode == 8 }.map(\.payload) == [[2,4,1],[2,4,2],[2,4,0]])
    #expect(radio.commands.filter { $0.opcode == 0xF2 }.map(\.payload) == [[4,0,11,1,3],[4,0,11,1,1],[4,0,11,1,0],[4,0,11,1,2]])
    #expect(radio.commands.filter { $0.opcode == 0xF3 }.allSatisfy { $0.payload == [0,11] })
    radio.applyWrites=false
    do { _ = try await session.setNoise(.adaptive);Issue.record("Inactive ANC acknowledged as active") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    #expect(session.state.noise == .off)
}

@Test @MainActor func redmi4ProRejectsUnverifiedIdentityAndFallsBackWithoutModes() async throws {
    for invalid:[UInt8] in [[4,7,22,23,24],[5,3,0x27,0x17,0x50,0x35,4,7,22,23,24],[5,3,0x5A,0x4D,0xEA,0x0B,4,7,22,23,24]] {
        let radio=XiaomiRadio(.redmi4pro)
        radio.deviceInfo=invalid
        let session=DeviceSession(transport:radio,name:"Redmi Buds 4 Pro",catalog:try xiaomiCatalog.get())
        defer { session.close() }
        do { try await session.open();Issue.record("Unexpected device identity accepted") } catch {}
        #expect(!session.ready && !session.canWrite(Command.setNoise))
        #expect(!radio.commands.contains { [8,9,0xF2,0xF3].contains($0.opcode) })
    }
    let system=XiaomiBatteryRadio()
    let fallback=DeviceSession(transport:system,name:"Redmi Buds 4 Pro",catalog:try xiaomiCatalog.get())
    defer { fallback.close() }
    try await fallback.open()
    #expect(fallback.ready && fallback.state.batteries[.left]?.percent == 65)
    #expect(fallback.model?.noiseOptions.isEmpty == true && !fallback.canWrite(Command.setNoise))
    #expect(system.frames == 0)
}

@Test @MainActor func redmi4ProRejectsUnknownStrengthAndNoANCProfilesIgnoreReplies() async throws {
    for profile in [XiaomiProfile.redmi4pro,.redmi6play,.redmi8active] {
        let radio=XiaomiRadio(profile)
        radio.config[11]=[1,7]
        let session=DeviceSession(transport:radio,name:profile.name,catalog:try xiaomiCatalog.get())
        defer { session.close() }
        if profile == .redmi4pro {
            do { try await session.open();Issue.record("Unknown strength accepted") } catch {}
            #expect(!session.ready)
        } else {
            try await session.open()
            try radio.emit(XiaomiFrame(type:0xC7,opcode:0xF4,sequence:77,payload:[4,0,11,1,3]))
            try radio.emit(XiaomiFrame(type:0xC7,opcode:0x0E,sequence:78,payload:[2,4,1]))
            #expect(session.ready && session.state.noise == nil)
        }
        #expect(!session.canWrite(Command.setNoise))
    }
}
