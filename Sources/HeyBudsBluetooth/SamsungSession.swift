import Foundation
import HeyBudsProtocol

@MainActor final class SamsungSession:AdditionalSession {
    private(set) var state=DeviceState()
    private(set) var model:DeviceModel?
    private(set) var ready=false
    var interactive=false
    var onChange:(() -> Void)?
    var onClose:((String?) -> Void)?
    private let profile:SamsungProfile?
    private let channel:ControlChannel<SamsungFrame>
    private var poll:Task<Void,Never>?
    private var generation=UUID()
    private let controls=RequestGate()
    private var statusRevision: UInt64 = 0
    private var latestStatus: DeviceState?
    private var awaitingStatus = false
    private var lastTraffic = ContinuousClock.now
    private var noiseChangeRevision: UInt64 = 0

    init(transport:EarbudTransport,name:String,catalog:ModelCatalog,timeout:Double=3) {
        profile=SamsungProfile.named(name,on:transport.serviceUUID)
        model=profile.flatMap { catalog.model(id:$0.modelID) }
        let legacy=profile?.legacy == true
        var codec=SamsungFrameCodec(legacy:legacy)
        channel=ControlChannel(transport:transport,timeout:timeout,decode:{ codec.feed($0) },reset:{ codec.reset() },acknowledge:{ frame in
            frame.command == 0x61 ? try? SamsungFrameCodec.encode(SamsungFrame(0x51,[0x61,0]),legacy:legacy) : nil
        })
        channel.onMessage={ [weak self] in self?.receive($0) }
        channel.onClose={ [weak self] reason in self?.close();self?.onClose?(reason) }
    }
    func open() async throws {
        guard profile != nil,model != nil else { throw ProtocolError.unsupported }
        let token=generation
        do {
            try await channel.open()
            // Known host handshake only; no time/firmware/account/serial operations.
            try await channel.send(SamsungFrameCodec.encode(SamsungFrame(0x51,[0]),legacy:profile?.legacy == true))
            try await channel.send(SamsungFrameCodec.encode(SamsungFrame(0x88,[1,1,0,1]),legacy:profile?.legacy == true))
            if latestStatus == nil { _ = try await readStatus() }
            try Task.checkCancellation();guard generation == token else { throw ProtocolError.disconnected }
            ready=true;onChange?()
        } catch { if generation == token { close() };throw error }
    }
    func initialize() async {
        guard ready else { return };let token=generation
        poll?.cancel();poll=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(self?.interactive == true ? 8 : 30)) } catch { return }
                guard let self,self.ready,self.generation == token else { return }
                await self.refresh()
            }
        }
    }
    func refresh() async {
        guard ready, !Task.isCancelled else { return }
        let token = generation
        do { try await controls.acquire() } catch { return }
        defer { controls.release() }
        guard ready, token == generation, !Task.isCancelled else { return }
        if awaitingStatus, lastTraffic.duration(to:.now) >= .seconds(60) {
            close(); onClose?(ProtocolError.timeout(0).localizedDescription)
            return
        }
        _ = try? await readStatus()
    }
    private func currentStatus() async throws -> DeviceState {
        let token = generation
        try await controls.acquire(); defer { controls.release() }
        guard ready, token == generation else { throw ProtocolError.disconnected }
        return try await readStatus()
    }
    private func readStatus() async throws -> DeviceState {
        let token=generation
        let previous = statusRevision
        // Extended status is also pushed unsolicited. Keep at most one GET outstanding.
        let request = awaitingStatus ? nil : try SamsungFrameCodec.encode(SamsungFrame(0x61),legacy:profile?.legacy == true)
        let frame: SamsungFrame
        do {
            frame = try await channel.request(request, retireOnTimeout:false, beforeSend:{
                if request != nil { self.awaitingStatus = true }
            }, matching:{ $0.command == 0x61 })
        } catch ProtocolError.timeout(0) where token == generation && previous != statusRevision && (request == nil || !ready) {
            // A push arrived while the channel was draining an ACK before it armed the wait.
            guard let latestStatus else { throw ProtocolError.invalidPayload }
            return latestStatus
        }
        guard generation == token else { throw ProtocolError.disconnected }
        guard let sample=profile?.status(frame.payload) else { throw ProtocolError.invalidPayload }
        return sample
    }
    private func receive(_ frame:SamsungFrame) {
        lastTraffic = .now
        if frame.command == 0x61 {
            awaitingStatus = false
            statusRevision &+= 1
            latestStatus = profile?.status(frame.payload)
            state = latestStatus ?? DeviceState()
            onChange?()
        } else if profile?.legacy == false,frame.command == 0x60,frame.payload.count >= 7 {
            let p=frame.payload
            for (offset,slot):(Int,BatterySlot) in [(1,.left),(2,.right),(6,.enclosure)] {
                SamsungProfile.battery(p[offset],slot:slot,charging:false,to:&state)
            }
            onChange?()
        } else if frame.command == 0x77,frame.payload.count == 1,
                  let mode=[UInt8(0):NoiseMode.off,1:.anc,2:.transparency,3:.adaptive][frame.payload[0]],profile?.noiseByte(mode) != nil {
            if state.noise != mode { noiseChangeRevision &+= 1 }
            state.noise=mode;onChange?()
        }
    }
    func canQuery(_ command:UInt16) -> Bool { model != nil && [Command.battery,Command.noise,Command.equalizer].contains(command) }
    func canWrite(_ command:UInt16,reading:UInt16?=nil) -> Bool {
        guard ready else { return false }
        let read:UInt16
        if command == Command.setNoise { read=Command.noise } else if command == Command.setEQ { read=Command.equalizer } else { return false }
        return (reading == nil || reading == read) && state.observedQueries.contains(read)
    }
    func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome {
        guard canWrite(Command.setNoise),let frame=profile?.noiseFrame(mode) else { throw ProtocolError.unsupported }
        return try await write(frame.command,payload:frame.payload,reportedNoise:mode) { $0.noise == mode }
    }
    func setEQ(_ id:UInt8) async throws -> WriteOutcome {
        guard canWrite(Command.setEQ),let payload=profile?.eqPayload(id) else { throw ProtocolError.unsupported }
        return try await write(0x86,payload:payload) { $0.eq == id }
    }
    func setTouchLocked(_ locked:Bool) async throws -> WriteOutcome {
        guard ready,let profile,profile.hasTouchControl else { throw ProtocolError.unsupported }
        let fresh=try await currentStatus()
        guard let current=fresh.samsungControls else { throw ProtocolError.invalidPayload }
        return try await write(0x90,payload:profile.touchLockPayload(locked,current:current)) { $0.samsungControls?.touchLocked == locked }
    }
    func setAmbientLevel(_ level:Int) async throws -> WriteOutcome {
        guard ready,profile == .buds4Pro,state.samsungControls?.ambientLevel != nil,
              (0...4).contains(level) else { throw ProtocolError.unsupported }
        return try await write(0x84,payload:[UInt8(level)]) { $0.samsungControls?.ambientLevel == level }
    }
    func setANCLevel(_ level:Int) async throws -> WriteOutcome {
        guard ready,profile == .buds4Pro,state.samsungControls?.ancLevel != nil,(0...4).contains(level) else { throw ProtocolError.unsupported }
        return try await write(0x83,payload:[UInt8(level)]) { $0.samsungControls?.ancLevel == level }
    }
    private func write(_ command:UInt8,payload:[UInt8],reportedNoise:NoiseMode?=nil,confirmed:(DeviceState) -> Bool) async throws -> WriteOutcome {
        let token=generation
        try await controls.acquire();defer { controls.release() }
        guard ready,generation == token else { throw ProtocolError.disconnected }
        // An intervening extended status can revoke individual controls while
        // the write waits behind another operation. Never use stale capability
        // evidence, or restore out-of-date touch preferences.
        switch command {
        case 0x78,0x80,0x98:
            guard canWrite(Command.setNoise) else { throw ProtocolError.unsupported }
        case 0x86:
            guard canWrite(Command.setEQ) else { throw ProtocolError.unsupported }
        case 0x83:
            guard state.samsungControls?.ancLevel != nil else { throw ProtocolError.unsupported }
        case 0x84:
            guard state.samsungControls?.ambientLevel != nil else { throw ProtocolError.unsupported }
        case 0x90:
            guard let profile,let current=state.samsungControls,
                  try profile.touchLockPayload(payload.first == 0,current:current) == payload else { throw ProtocolError.unsupported }
        default:throw ProtocolError.unsupported
        }
        var baseline: UInt64 = 0
        var noiseBaseline: UInt64 = 0
        var pendingBeforeWrite = false
        try await channel.send(SamsungFrameCodec.encode(SamsungFrame(command,payload),legacy:profile?.legacy == true),beforeSend:{
            baseline = self.statusRevision
            noiseBaseline = self.noiseChangeRevision
            pendingBeforeWrite = self.awaitingStatus
        })
        func observedChange() -> Bool {
            if let reportedNoise {
                guard state.noise == reportedNoise else { return false }
                if noiseBaseline != noiseChangeRevision { return true }
            }
            // A late reply to a GET sent before this write can update the UI only.
            return statusRevision &- baseline > (pendingBeforeWrite ? 1 : 0) && latestStatus.map(confirmed) == true
        }
        for attempt in 0..<6 {
            try Task.checkCancellation();guard ready,generation == token else { throw ProtocolError.disconnected }
            if observedChange() { return .confirmed }
            do { _ = try await readStatus() }
            catch ProtocolError.timeout(0) where ready && generation == token && observedChange() { return .confirmed }
            guard ready,generation == token else { throw ProtocolError.disconnected }
            if observedChange() { return .confirmed }
            if attempt < 5 { try await Task.sleep(for:.milliseconds(200)) }
        }
        throw ProtocolError.readbackMismatch
    }
    func close() {
        ready=false;generation=UUID();poll?.cancel();poll=nil;channel.close()
        awaitingStatus=false;latestStatus=nil;state=DeviceState();onChange?()
    }
}
