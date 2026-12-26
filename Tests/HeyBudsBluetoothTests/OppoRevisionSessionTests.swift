import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class CounterRadio:EarbudTransport {
    var onEvent:((TransportEvent) -> Void)?
    let label="Mock"
    var product:[UInt8]=[0x20,0,6]
    var counter:UInt8=245
    var echo=false, alternate=true, game:UInt8=0, noise:UInt8=1
    var gestureBytes:[UInt8]=[2,1,1,2,1,2,1,3,6]
    var commands=[OPOFrame]()
    var ignoreSwitch=false, dropSwitch=false
    var serviceUUID:String?
    func open() async throws {}
    func close() {}
    func send(_ bytes:Data) async throws {
        var codec=OPOFrameCodec()
        let request=try #require(codec.feed(bytes).first)
        commands.append(request)
        counter &+= 1
        func deliver(_ frame:OPOFrame) throws {
            var raw=try OPOFrameCodec.encode(frame)
            if alternate { raw[2]=4 }
            onEvent?(.data(raw))
        }
        let cmd=request.command | 0x8000
        let payload:[UInt8]
        switch request.command {
        case Command.capabilities:payload=[0,255,255]
        case Command.product:payload=[0]+product
        case Command.battery:payload=[0,1,1,52]
        case Command.noise:
            try deliver(OPOFrame(command:cmd,sequence:counter,payload:[0,2,2,11]))
            payload=[0,1,1,noise]
        case Command.setNoise:noise=request.payload[2]; payload=[0]
        case Command.setSwitch:
            if !ignoreSwitch { game=request.payload[1] }
            payload=[0]
        case Command.switches:
            if dropSwitch { return }
            try deliver(OPOFrame(command:cmd,sequence:counter,payload:[0,1,17,1]))
            try deliver(OPOFrame(command:cmd,sequence:counter &- 1,payload:[0,1,6,game^1]))
            try deliver(OPOFrame(command:0x8106,sequence:counter,payload:[0,1,1,1]))
            payload=[0,1,6,game]
        case Command.gestures:payload=[0]+gestureBytes
        case Command.setGestures:gestureBytes=request.payload; payload=[0]
        default:payload=[0]
        }
        if echo && request.command == Command.battery {
            try deliver(OPOFrame(command:cmd,sequence:counter,payload:[0,1,1,5]))
        }
        try deliver(OPOFrame(command:cmd,sequence:echo ? request.sequence : counter,payload:payload))
    }
}

@Test @MainActor func realmeCounterRepliesRequireIdentityPayloadAndFreshness() async throws {
    let radio=CounterRadio()
    let session=DeviceSession(transport:radio,name:"realme Buds T100",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.model?.id == "061412")
    _ = try await session.query(Command.switches,payload:[1,6])
    #expect(session.state.batteries[.left]?.percent == 52)
    #expect(session.state.switches == [6:false])
    let game=try #require(session.gameFeature)
    #expect(try await session.setFeature(game,enabled:true) == .confirmed)
    #expect(session.state.switches == [6:true])
    let previous=radio.onEvent
    session.close()
    radio.counter=22
    try await session.open()
    previous?(.data(try OPOFrameCodec.encode(OPOFrame(command:0x0204,payload:[1,1,1,5]))))
    #expect(session.state.batteries[.left]?.percent == 52 && session.state.switches.isEmpty)
}

@Test @MainActor func airProDiscardsHoldCycleAndReadsOneByteANC() async throws {
    let radio=CounterRadio()
    radio.product=[6,0,32]
    radio.serviceUUID="00001101-0000-1000-8000-00805F9B34FB"
    radio.alternate=false
    let session=DeviceSession(transport:radio,name:"realme Buds Air Pro",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    _ = try await session.query(Command.noise,payload:[1,1])
    #expect(session.state.noise == .off)
    #expect(try await session.setNoise(.anc) == .confirmed)
    #expect(radio.noise == 8)
    #expect(try await session.setNoise(.transparency) == .confirmed)
    #expect(radio.noise == 2)
}

@Test @MainActor func t110AndT01PreserveOtherGestureRows() async throws {
    for (name,product) in [("T110",UInt8(0x28)),("T01",0x44)] {
        let radio=CounterRadio()
        radio.product=[0x12,product,6]
        radio.alternate=name == "T110"
        let session=DeviceSession(transport:radio,name:"realme Buds "+name,catalog:try ModelCatalog())
        defer { session.close() }
        try await session.open()
        _ = try await session.query(Command.gestures)
        let entry=try #require(session.state.gestures.first)
        radio.gestureBytes[8]=11 // Concurrent change to the other side.
        #expect(try await session.setGesture(entry,action:11) == .confirmed)
        #expect(radio.commands.suffix(3).map(\.command) == [Command.gestures,Command.setGestures,Command.gestures])
        #expect(radio.gestureBytes == [2,1,1,2,11,2,1,3,11])
        #expect(session.gestureActions(entry).isEmpty)
    }
}

@Test @MainActor func t200xAndLiteDoNotAdoptCounterMatching() async throws {
    for (name,byte) in [("T200x",UInt8(0x58)),("T200 Lite",0x50)] {
        let radio=CounterRadio()
        radio.echo=true
        radio.product=[0x52,byte,6]
        let session=DeviceSession(transport:radio,name:"realme Buds "+name,catalog:try ModelCatalog())
        defer { session.close() }
        try await session.open()
        #expect(session.state.batteries[.left]?.percent == 52)
    }
}

@Test @MainActor func unverifiedAndConflictingProductsStayReadOnly() async throws {
    for product:[UInt8] in [[0x50,0xF4,6],[0x52,0x78,6],[0x20,0,6],[6,0,32]] {
        let radio=MockTransport()
        radio.handler={ f in
            switch f.command {
            case Command.product:return [0]+product
            case Command.capabilities:return [0,255,255]
            case Command.battery:return [0,1,1,41]
            case Command.noise:return [0,1,1,8]
            default:return [0]
            }
        }
        let session=DeviceSession(transport:radio,name:"Renamed",catalog:try ModelCatalog(),family:.oppo)
        defer { session.close() }
        try await session.open()
        session.setModelOverride("066452")
        await session.initialize()
        #expect(session.state.batteries[.left]?.percent == 41)
        #expect(!Command.allowedWrites.contains { session.canWrite($0) })
        #expect(!radio.commands.contains { Command.allowedWrites.contains($0.command) })
    }
}

@Test @MainActor func air7ProRepeatsOnlyReadsAndRejectsStaleEQ() async throws {
    let radio=MockTransport()
    var reads=0
    radio.handler={ f in
        switch f.command {
        case Command.product:return [0,0x12,0x4C,6]
        case Command.capabilities:return [0,255,255]
        case Command.battery:return [0,1,1,41]
        case Command.noise:reads+=1;return [0,1,1,reads < 3 ? 1 : 8]
        case Command.equalizer:return [0,1]
        default:return [0]
        }
    }
    let session=DeviceSession(transport:radio,name:"Renamed",catalog:try ModelCatalog(),family:.oppo)
    defer { session.close() }
    try await session.open()
    _ = try await session.query(Command.noise,payload:[1,1])
    #expect(try await session.setNoise(.deep) == .confirmed)
    #expect(reads == 3 && radio.commands.filter { $0.command == Command.setNoise }.count == 1)
    _ = try await session.query(Command.equalizer)
    do { _ = try await session.setEQ(3); Issue.record("Stale EQ confirmed") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
}

@Test @MainActor func counterReadTimeoutDisablesWritesUntilReconnect() async throws {
    let radio=CounterRadio()
    let session=DeviceSession(transport:radio,name:"realme Buds T100",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    _ = try await session.query(Command.switches,payload:[1,6])
    let game=try #require(session.gameFeature)
    #expect(session.canSetFeature(game))
    radio.dropSwitch=true
    await #expect(throws:ProtocolError.timeout(Command.switches)) {
        try await session.query(Command.switches,payload:[1,6],timeout:0.03)
    }
    #expect(!session.canSetFeature(game))
    await #expect(throws:ProtocolError.unsupported) { try await session.setFeature(game,enabled:true) }
    #expect(!radio.commands.contains { $0.command == Command.setSwitch })
    session.close()
    radio.dropSwitch=false
    try await session.open()
    _ = try await session.query(Command.switches,payload:[1,6])
    #expect(session.canSetFeature(game))
}

@Test @MainActor func noProductOrManualOverrideCannotEnableRevisionWrites() async throws {
    for product:[UInt8] in [[1],[0,0x12,0x4C,6],[0,0x10,0xC4,6]] {
        let radio=MockTransport()
        radio.handler={ frame in
            switch frame.command {
            case Command.product:return product
            case Command.capabilities:return [0,255,255]
            case Command.battery:return [0,1,1,61]
            case Command.noise:return [0,1,1,8]
            default:return [0]
            }
        }
        let session=DeviceSession(transport:radio,name:"realme Buds Air7 Pro",catalog:try ModelCatalog())
        defer { session.close() }
        try await session.open()
        _ = try await session.query(Command.noise,payload:[1,1])
        if product == [1] { #expect(!session.canWrite(Command.setNoise,reading:Command.noise)) }
        if session.model?.id == "064C12",session.state.productID != nil {
            #expect(session.canWrite(Command.setNoise,reading:Command.noise))
            session.setModelOverride("06C410")
            #expect(session.state.noise == nil)
            _ = try await session.query(Command.noise,payload:[1,1])
            #expect(!session.canWrite(Command.setNoise,reading:Command.noise))
        }
        session.setModelOverride("066452")
        radio.onEvent?(.data(try OPOFrameCodec.encode(OPOFrame(command:0x0204,payload:[3,1,1,8]))))
        await #expect(throws:ProtocolError.unsupported) { try await session.setNoise(.deep) }
        #expect(session.state.batteries[.left]?.percent == 61)
        #expect(!radio.commands.contains { Command.allowedWrites.contains($0.command) })
    }
}

@Test @MainActor func bitmapReadOnlyQueriesSurviveScopedControls() async throws {
    let radio=MockTransport()
    radio.handler={ frame in
        switch frame.command {
        case Command.product:return [0,0x12,0x3C,6]
        case Command.capabilities:return [0,16,0,66,0,4]
        case Command.battery:return [0,1,1,55]
        case Command.wear:return [0,1,1,2]
        case Command.codec:return [0,2]
        case 0x0200:return [0,2,2,1]
        case Command.switches:return [0,1,frame.payload[1],0]
        default:return [0]
        }
    }
    let session=DeviceSession(transport:radio,name:"realme Buds T310",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    await session.initialize()
    #expect(session.state.placement[.left] == 2 && session.state.codec == "AAC")
    #expect(radio.commands.contains { $0.command == Command.customEQ })
    #expect(!radio.commands.contains { $0.command == 0x0205 || $0.command == 0x0201 })
    #expect(!session.canWrite(Command.setCustomEQ,reading:Command.customEQ))
}

@Test @MainActor func genericSPPRequiresAirProNameAndConfirmedProduct() async throws {
    for name in ["Renamed","realme Buds Air Pro"] {
        let radio=CounterRadio()
        radio.echo=true
        radio.alternate=false
        radio.serviceUUID="00001101-0000-1000-8000-00805F9B34FB"
        radio.product=[0x12,0x4C,6]
        let session=DeviceSession(transport:radio,name:name,catalog:try ModelCatalog(),family:.oppo)
        defer { session.close() }
        await #expect(throws:ProtocolError.unsupported) { try await session.open() }
        #expect(!session.ready)
        #expect(radio.commands.map(\.command) == (name == "Renamed" ? [] : [Command.product]))
    }
}

@Test @MainActor func concurrentChangeToGestureTargetPreventsTableOverwrite() async throws {
    let radio=CounterRadio()
    radio.product=[0x12,0x28,6]
    let session=DeviceSession(transport:radio,name:"realme Buds T110",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    _ = try await session.query(Command.gestures)
    let entry=try #require(session.state.gestures.first)
    radio.gestureBytes[4]=6
    await #expect(throws:ProtocolError.invalidPayload) { try await session.setGesture(entry,action:11) }
    #expect(!radio.commands.contains { $0.command == Command.setGestures })
}

@Test @MainActor func budsZ2DelayedReadbackUsesItsOwnModeTable() async throws {
    let radio=MockTransport()
    var reads=0
    radio.handler={ frame in
        switch frame.command {
        case Command.product:return [0,0x14,0x10,6]
        case Command.capabilities:return [0,0,1]
        case Command.noise:reads+=1;return [0,1,1,reads < 3 ? 1 : 8]
        default:return [0]
        }
    }
    let session=DeviceSession(transport:radio,name:"OnePlus Buds Z2",catalog:try ModelCatalog())
    defer { session.close() }
    try await session.open()
    _ = try await session.query(Command.noise,payload:[1,1])
    #expect(session.state.noise == .off)
    #expect(try await session.setNoise(.deep) == .confirmed)
    #expect(session.state.noise == .deep)
    #expect(radio.commands.filter { $0.command == Command.setNoise }.map(\.payload) == [[1,1,8]])
}
