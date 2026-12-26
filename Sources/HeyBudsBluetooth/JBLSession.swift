import Foundation
import HeyBudsProtocol

@MainActor final class JBLSession:AdditionalSession {
    private(set) var state=DeviceState()
    private(set) var model:DeviceModel?
    private(set) var ready=false
    var interactive=false
    var onChange:(() -> Void)?
    var onClose:((String?) -> Void)?
    private let profile:JBLProfile?
    private let channel:ControlChannel<JBLFrame>
    private let operations=RequestGate()
    private var active=false,generation=UUID()
    private var poll:Task<Void,Never>?
    private var lastSend:ContinuousClock.Instant?
    private let minimumInterval:Duration
    private let learning: Bool
    init(transport:EarbudTransport,name:String,catalog:ModelCatalog,timeout:Double=8,minimumInterval:Duration = .seconds(2),learning:Bool=false) {
        self.minimumInterval=minimumInterval
        self.learning=learning
        if learning {
            // Both BLE decoders share the Protocol 3 noise frames. No
            // model-specific information query or RACE fallback is used.
            profile = transport.serviceUUID == JBLProfile.service ? .tune230 : nil
            model = .readOnly(name: LocalService.jbl.label, family: .jbl)
        } else {
            profile=JBLProfile.named(name);model=profile.flatMap { catalog.model(id:$0.modelID) }
        }
        var codec=JBLFrameCodec(profile:profile ?? .tune230)
        channel=ControlChannel(transport:transport,timeout:timeout,decode:{ codec.feed($0) },reset:{ codec.reset() })
        channel.onClose={ [weak self] reason in self?.close();self?.onClose?(reason) }
    }
    private func check(_ token:UUID) throws { try Task.checkCancellation();guard active,generation == token else { throw ProtocolError.disconnected } }
    private func spacing() async throws {
        let token=generation
        if profile?.usesBLE == true,let lastSend {
            let deadline=lastSend.advanced(by:minimumInterval)
            if ContinuousClock.now < deadline { try await Task.sleep(until:deadline,clock:.continuous) }
        }
        try check(token);lastSend=ContinuousClock.now
    }
    private func readNoise() async throws {
        guard let profile else { throw ProtocolError.unsupported };let token=generation
        try await spacing()
        let reply=try await channel.request(JBLFrameCodec.encode(profile.noiseRead,profile:profile),matching:{
            $0.command == profile.noiseRead.command && (profile.usesBLE ? $0.payload.first == 0x12 : $0.payload.count >= 4)
        })
        try check(token)
        let reported=profile.noise(reply)
        state.noise=reported
        // Keep TalkThru distinct during learning. A profile without a decoder
        // for it can still recognize the envelope without inventing a mode.
        guard state.noise != nil || (profile.usesBLE && reply.payload == [0x12,1,0,2,0,3,1]) else { throw ProtocolError.invalidPayload }
        state.observedQueries.insert(Command.noise);onChange?()
    }
    private func readBattery() async throws {
        guard !learning else { return }
        let token=generation
        if profile == .tune230 {
            try await spacing()
            // No battery report must not break working noise controls.
            // This optional read is isolated by its own reply opcode.
            let query=try JBLFrameCodec.encode(JBLFrame(0x25,[0]),profile:.tune230)
            var readings:[BatterySlot:BatteryReading]?
            do {
                let frame=try await channel.request(query,timeout:min(channel.timeout,2),retireOnTimeout:false,matching:{ $0.command == 0x25 && $0.payload.first == 1 })
                readings=JBLProfile.tune230.tuneBattery(frame)
            } catch ProtocolError.timeout { }
            try check(token)
            state.batteries=readings ?? [:]
            if readings == nil { state.observedQueries.remove(Command.battery) }
            else { state.observedQueries.insert(Command.battery) }
            onChange?();return
        }
        guard profile == .waveBuds2 else { return }
        try await spacing()
        let reply=try await channel.request(JBLFrameCodec.encode(JBLProfile.informationRead,profile:.waveBuds2),matching:{ $0.command == 6 && $0.payload.first == 2 })
        try check(token);guard let sample=profile?.information(reply.payload) else { throw ProtocolError.invalidPayload }
        state.batteries=sample.batteries;state.firmware=sample.firmware;state.observedQueries.formUnion(sample.observedQueries);onChange?()
    }
    func open() async throws {
        guard let profile,model != nil,!active else { throw ProtocolError.unsupported };let token=generation;active=true
        do {
            try await channel.open()
            if !learning {
                if profile.usesBLE { try await spacing();try await channel.send(JBLFrameCodec.encode(JBLFrame(0x9B,[1,1]),profile:profile)) }
                try await readNoise();try await readBattery()
            }
            try check(token);ready=true;onChange?()
        } catch { if generation == token { close() };throw error }
    }
    func initialize() async {
        guard ready else { return };let token=generation;poll?.cancel()
        poll=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(self?.interactive == true ? 12 : 30)) } catch { return }
                guard let self,self.ready,self.generation == token else { return };await self.refresh()
            }
        }
    }
    func refresh() async {
        guard ready else { return };let token=generation
        do { try await operations.acquire();defer { operations.release() };try check(token);try await readNoise();try await readBattery() }
        catch { if generation == token { close();onClose?(error.localizedDescription) } }
    }
    func canQuery(_ command:UInt16) -> Bool { profile != nil && (command == Command.noise || (!learning && profile == .tune230 && command == Command.battery) || (profile == .waveBuds2 && [Command.battery,Command.firmware].contains(command))) }
    func canWrite(_ command:UInt16,reading:UInt16?=nil) -> Bool { ready && command == Command.setNoise && (reading == nil || reading == Command.noise) && state.observedQueries.contains(Command.noise) }
    func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome {
        guard !learning || (mode != .talkThru && state.noise != nil && state.noise != .talkThru),canWrite(Command.setNoise),let profile,let frame=profile.noiseWrite(mode) else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        try await spacing();try await channel.send(JBLFrameCodec.encode(frame,profile:profile))
        for attempt in 0..<4 {
            try check(token);try await readNoise();try check(token);if state.noise == mode { return .confirmed }
            if attempt < 3 { try await Task.sleep(for:.milliseconds(200)) }
        }
        throw ProtocolError.readbackMismatch
    }
    func close() { active=false;ready=false;generation=UUID();poll?.cancel();poll=nil;channel.close();state=DeviceState();lastSend=nil;onChange?() }
}

extension JBLSession: LocalLink {
    func readStatus(initial: Bool) async throws {
        guard ready, learning else { throw ProtocolError.unsupported }
    }
    func sample(_ key: LocalControl) async throws -> LocalValue {
        guard learning, ready, key == .listening else { throw ProtocolError.unsupported }
        try await readNoise()
        guard let mode = state.noise else { throw ProtocolError.invalidPayload }
        return .mode(mode)
    }
    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome {
        guard learning, key == .listening, case .mode(let mode) = value else { throw ProtocolError.unsupported }
        return try await setNoise(mode)
    }
}
