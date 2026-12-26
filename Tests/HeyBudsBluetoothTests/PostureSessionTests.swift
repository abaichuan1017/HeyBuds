import Foundation
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

@MainActor private final class PostureRadio: BLESubmitting {
    let label = "Mock"
    var onEvent: ((TransportEvent) -> Void)?
    var delayHistory = false
    var capable = true, apply = true, worn = true, calibrated = true, calibrationEvent = true
    var requests: [OPOFrame] = []
    var switches: [UInt8: UInt8] = [0x22:0, 0x23:0, 0x24:0]
    func open() async throws {}
    func close() {}
    var beforeWrite: ((OPOFrame) -> Void)?
    func send(_ bytes: Data) async throws { try await submit(bytes) {} }
    func submit(_ bytes: Data, willWrite: () throws -> Void) async throws {
        var codec = OPOFrameCodec()
        let q = try #require(codec.feed(bytes).first)
        beforeWrite?(q)
        try willWrite()
        requests.append(q)
        func emit(_ command: UInt16, _ payload: [UInt8]) throws {
            let raw = try OPOFrameCodec.encode(.init(command: command, sequence: q.sequence, payload: payload))
            onEvent?(.data(raw))
        }
        var response: [UInt8] = [0]
        switch q.command {
        case Command.product: response += [0x10, 0xEC, 0x06]
        case Command.capabilities: response += [0x90, 0, 8, 0, 0, capable ? 1 : 0]
        case Command.battery: response += [1,1,80]
        case Command.wear: response += [2,1,3,2,worn ? 3 : 4]
        case Command.switches:
            if q.payload.contains(0x22) {
                response += [UInt8(switches.count)]
                for id in switches.keys.sorted() { response += [id, switches[id]!] }
            } else { response += [1,0x11,1] }
        case Command.setSwitch: if apply { switches[q.payload[0]] = q.payload[1] }
        case PostureCodec.calibration: response += [calibrated ? 1 : 0]
        case PostureCodec.detection:
            if q.payload == [6,1] && calibrationEvent {
                if apply { calibrated = true }
                try emit(PostureCodec.event, [1,0])
            }
        case PostureCodec.history:
            if delayHistory { return }
            let stamp = Array(q.payload.prefix(4))
            for seconds: UInt8 in [20, 30] {
                try emit(PostureCodec.event, [3,1] + stamp + [seconds,0,10,0,0,0,80,0])
            }
            try emit(PostureCodec.event, [3,0])
            return
        default: break
        }
        try emit(q.command | 0x8000, response)
    }
}

@Test @MainActor func postureIsOptInAndNeverOverwritesOrdinarySwitches() async throws {
    for capable in [false, true] {
        let radio = PostureRadio()
        radio.capable = capable
        let session = DeviceSession(transport: radio, name: "OPPO Enco X4", catalog: try ModelCatalog())
        defer { session.close() }
        try await session.open()
        await session.refresh()
        #expect(!radio.requests.contains { $0.command == PostureCodec.history || $0.command == PostureCodec.calibration ||
            ($0.command == Command.switches && $0.payload.contains(0x22)) })
        if !capable {
            #expect(session.openPosture() == nil)
            continue
        }
        let reader = try #require(session.openPosture())
        let before = session.state.switches
        await reader.refresh()
        #expect(reader.problem == nil)
        #expect(reader.hours.count == 1 && reader.hours.values.first?.worn == 40)
        #expect(reader.switches[0x3C] == nil && !reader.canChange(0x3C, to: true))
        #expect(!reader.canChange(0x23, to: true))
        await reader.set(0x22, enabled: true)
        #expect(reader.switches[0x22] == true && reader.canChange(0x23, to: true))
        #expect(session.state.switches == before)
        radio.apply = false
        await reader.set(0x23, enabled: true)
        #expect(reader.problem == .unconfirmed && reader.switches.isEmpty)
        reader.stop()
        let count = radio.requests.count
        await reader.refresh()
        await reader.set(0x22, enabled: true)
        #expect(radio.requests.count == count && reader.hours.isEmpty)
    }
}

@Test @MainActor func postureCalibrationChecksBothEarsAndRequiresSensorAndReadback() async throws {
    let radio = PostureRadio()
    radio.calibrated = false
    radio.worn = false
    let session = DeviceSession(transport: radio, name: "OPPO Enco X4", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    let reader = try #require(session.openPosture())
    await reader.refresh()
    #expect(!reader.canChange(0x22, to: true))
    await reader.calibrate()
    #expect(reader.problem == .wearBoth)
    #expect(!radio.requests.contains { $0.command == PostureCodec.detection })
    radio.worn = true
    radio.apply = false
    await reader.calibrate()
    #expect(reader.problem == .calibration && reader.calibrated == false)
    radio.apply = true
    await reader.calibrate()
    #expect(reader.calibrated == true && reader.problem == nil)
    radio.calibrationEvent = false
    let task = Task { await reader.calibrate() }
    for _ in 0..<100 where radio.requests.last?.command != PostureCodec.detection { await Task.yield() }
    #expect(reader.calibrating)
    reader.stop()
    await task.value
    for _ in 0..<100 where radio.requests.last?.payload != [6,0] { await Task.yield() }
    #expect(radio.requests.last?.payload == [6,0])
    #expect(!reader.active && reader.calibrated == nil)
}

@Test @MainActor func postureDismissalDoesNotBlockPlaybackControlsOrLeakDiagnostics() async throws {
    let radio = PostureRadio()
    radio.delayHistory = true
    let session = DeviceSession(transport: radio, name: "OPPO Enco X4", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    var diagnostics = [String]()
    session.onDiagnostic = { diagnostics.append($0) }
    let reader = try #require(session.openPosture())
    let task = Task { await reader.refresh() }
    for _ in 0..<300 where radio.requests.last?.command != PostureCodec.history { await Task.yield() }
    #expect(radio.requests.last?.command == PostureCodec.history)
    reader.stop()
    await task.value
    radio.onEvent?(.data(try OPOFrameCodec.encode(.init(command: PostureCodec.event, payload: [3,0]))))
    #expect(session.ready && diagnostics.isEmpty && reader.hours.isEmpty)
    let battery = try await session.query(Command.battery, timeout: 0.3)
    #expect(battery.command == 0x8106)
}

@Test @MainActor func postureSwitchQueuedBeforeOptOutNeverReachesTheDevice() async throws {
    let radio = PostureRadio()
    let session = DeviceSession(transport: radio, name: "OPPO Enco X4", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    let reader = try #require(session.openPosture())
    await reader.refresh()
    #expect(reader.canChange(0x22, to: true))
    radio.beforeWrite = { [weak reader] request in
        if request.command == Command.setSwitch { reader?.stop() }
    }
    await reader.set(0x22, enabled: true)
    #expect(!reader.active)
    #expect(!radio.requests.contains { $0.command == Command.setSwitch })
    #expect(radio.switches[0x22] == 0)
    #expect(session.ready)
}
