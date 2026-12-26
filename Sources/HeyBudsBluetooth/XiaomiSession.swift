// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor private final class XiaomiAuthContext {
    var machine:XiaomiCommandAuth?
    var failure:Error?
    func reply(_ frame:XiaomiFrame) -> Data? {
        guard machine != nil,[UInt8(0x50),0x51].contains(frame.opcode) else { return nil }
        do { return try machine?.receive(frame).map(XiaomiFrameCodec.encode) }
        catch { failure=error;return nil }
    }
}

/// A model-bound MMA session. It shares request lifetimes with the other
/// backends, but never their command IDs, codecs, authentication or state.
@MainActor final class XiaomiSession:AdditionalSession {
    private(set) var state=DeviceState()
    private(set) var model:DeviceModel?
    private(set) var ready=false
    var interactive=false
    var onChange:(() -> Void)?
    var onClose:((String?) -> Void)?
    var onDiagnostic:((String) -> Void)?
    private let profile:XiaomiProfile?
    private let channel:ControlChannel<XiaomiFrame>
    private let authentication=XiaomiAuthContext()
    private let operations=RequestGate()
    private let authTimeout:Double
    private var active=false,identified=false,wearUnavailable=false
    private var generation=UUID(),sequence:UInt8=2
    private var retiredSequences:Set<UInt8>=[]
    private var configs:[UInt16:[UInt8]]=[:]
    private var unavailable:Set<UInt16>=[]
    // One spatial control, three observed read paths. The 8 Pro can expose its
    // state on 30 while 29 remains the write register. Never probe by writing.
    private enum SpatialPath:CaseIterable {
        case mirror, app, legacy
        var type:UInt8 { self == .legacy ? 0xC0 : 0xC4 }
        var readID:UInt16 { self == .mirror ? 30 : 29 }
    }
    private var redmiSpatialPath:SpatialPath?
    private var observedGestureRows:Set<UInt8>=[]
    private var observedFind=false
    private var noiseRevision:UInt64=0
    private var noiseStrengths:[NoiseMode:UInt8]=[:]
    private var poll:Task<Void,Never>?

    init(transport:EarbudTransport,name:String,catalog:ModelCatalog,timeout:Double=2.5,authTimeout:Double=12) {
        self.authTimeout=authTimeout
        let selected=XiaomiProfile.named(name);profile=selected
        model=selected.flatMap { catalog.model(id:$0.modelID) }
        let auth=authentication
        var codec=XiaomiFrameCodec()
        channel=ControlChannel(transport:transport,timeout:timeout,decode:{ codec.feed($0) },reset:{ codec.reset() },acknowledge:{ frame in
            if let response=auth.reply(frame) { return response }
            guard frame.needsReply,[UInt8(0x0E),0xF4].contains(frame.opcode) else { return nil }
            // The 8 Pro can send C4 app notifications alongside its C0 Mac traffic.
            let target:UInt8=selected == .redmi8pro && frame.type & 7 == 4 ? 4 : (selected?.requestType ?? 0xC4) & 7
            return try? XiaomiFrameCodec.encode(frame.reply(type:target))
        })
        channel.onMessage={ [weak self] frame in self?.notification(frame) }
        channel.onClose={ [weak self] reason in self?.close();self?.onClose?(reason) }
    }
    private var allowedConfigs:Set<UInt16> { Set(model?.function["xiaomiConfigIDs"].elements.compactMap { $0.int.flatMap(UInt16.init(exactly:)) } ?? []) }
    private func acceptsReply(_ frame:XiaomiFrame,type:UInt8) -> Bool {
        !frame.isRequest && (frame.type & 7 == type & 7 || frame.type & 7 == 7)
    }
    private func check(_ token:UUID) throws {
        try Task.checkCancellation();guard active,generation == token else { throw ProtocolError.disconnected }
    }
    private func nextSequence() throws -> UInt8 {
        for _ in 0..<256 {
            let next=sequence;sequence &+= 1
            if !retiredSequences.contains(next) { return next }
        }
        close();onClose?(ProtocolError.disconnected.localizedDescription);throw ProtocolError.disconnected
    }
    func open() async throws {
        guard let profile,!profile.systemBatteryOnly,model != nil,!active else { throw ProtocolError.unsupported }
        active=true;let token=generation
        do {
            try await channel.open();try check(token)
            if profile.requiresAuthentication {
                authentication.machine=try XiaomiCommandAuth(type:profile.requestType,sequence:0,challenge:(0..<16).map { _ in UInt8.random(in:0...255) })
                let start=try authentication.machine!.start()
                _ = try await channel.request(XiaomiFrameCodec.encode(start),timeout:authTimeout,matching:{ [authentication] _ in
                    authentication.failure != nil || authentication.machine?.ready == true
                })
                try check(token)
                if let error=authentication.failure { throw error }
                guard authentication.machine?.ready == true else { throw ProtocolError.invalidPayload }
                authentication.machine=nil
            }
            try await readInfo();try check(token)
            // A failed identity or state probe lets the factory try System.
            if profile == .redmi4pro { _ = try await readRedmi4Noise();try check(token) }
            ready=true;onChange?()
        } catch { if generation == token { close() };throw error }
    }
    private func request(_ opcode:UInt8,_ payload:[UInt8],optional:Bool=false,type:UInt8?=nil) async throws -> XiaomiFrame {
        let token=generation,seq=try nextSequence()
        let target=type ?? profile?.requestType ?? 0xC4
        let bytes=try XiaomiFrameCodec.encode(XiaomiFrame(type:target,opcode:opcode,sequence:seq,payload:payload))
        do {
            let timeout=optional ? min(channel.timeout,opcode == 0xF2 ? 1 : 0.8) : nil
            let result=try await channel.request(bytes,timeout:timeout,retireOnTimeout:!optional,matching:{ [self] frame in
                acceptsReply(frame,type:target) && frame.opcode == opcode && frame.sequence == seq
            })
            try check(token)
            guard result.status == 0 else { throw ProtocolError.rejected(result.status) }
            return result
        } catch {
            if optional,generation == token,(error as? ProtocolError) == .timeout(0) { retiredSequences.insert(seq) }
            throw error
        }
    }
    private func send(_ opcode:UInt8,_ payload:[UInt8]) async throws {
        let token=generation,seq=try nextSequence()
        try await channel.send(XiaomiFrameCodec.encode(XiaomiFrame(type:profile?.requestType ?? 0xC4,opcode:opcode,sequence:seq,payload:payload)))
        try check(token)
    }
    private func readInfo() async throws {
        guard let profile else { throw ProtocolError.unsupported }
        let token=generation,seq=try nextSequence()
        let frame=try await channel.request(XiaomiFrameCodec.encode(XiaomiFrame(type:profile.requestType,opcode:2,sequence:seq,payload:profile.deviceInfoMask)),matching:{ [self] frame in
            if acceptsReply(frame,type:profile.requestType),frame.opcode == 2,frame.sequence == seq { return true }
            return profile == .redmi6lite && frame.isRequest && frame.opcode == 0x0E &&
                XiaomiProtocol.records(frame.payload,idBytes:1)?[0].flatMap(XiaomiProtocol.batteries) != nil
        })
        try check(token)
        if frame.opcode == 0x0E {
            notification(frame)
            guard state.observedQueries.contains(Command.battery) else { throw ProtocolError.invalidPayload }
            identified=true;return
        }
        guard frame.status == 0,let records=XiaomiProtocol.records(frame.payload,idBytes:1) else { throw ProtocolError.invalidPayload }
        // A battery-only response may omit the identity, but a supplied identity must match.
        if records[3] != nil {
            guard let identity=XiaomiProtocol.identity(records) else { throw ProtocolError.invalidPayload }
            guard profile.accepts(vendor:identity.vendor,product:identity.product) else { throw ProtocolError.unsupported }
            state.productID=String(format:"%04X:%04X",identity.vendor,identity.product)
        } else if ![.clip,.redmi6lite,.buds4pro].contains(profile) { throw ProtocolError.invalidPayload }
        guard let bytes=records[7],applyBattery(bytes) else { throw ProtocolError.invalidPayload }
        let firmware=records[1].flatMap { XiaomiProtocol.firmware($0,for:profile) }
        if profile == .redmi8pro, !identified || firmware != state.firmware {
            onDiagnostic?(firmware == nil ? "Redmi DeviceInfo firmware unavailable" : "Redmi DeviceInfo firmware reported")
        }
        if let firmware {
            state.firmware=firmware;state.observedQueries.insert(Command.firmware)
        } else if profile == .redmi8pro {
            state.firmware=nil;state.observedQueries.remove(Command.firmware)
        }
        identified=true;onChange?()
    }
    /// Publish a DeviceInfo/notification battery triple.
    /// The verified Buds 4 Pro firmware reports 0 for a bud that has no reading;
    /// showing 0% there is wrong, so that slot is cleared instead.
    private func applyBattery(_ bytes:[UInt8]) -> Bool {
        guard var batteries=XiaomiProtocol.batteries(bytes) else { return false }
        if profile?.zeroBatteryIsUnknown == true {
            for (slot,reading) in batteries where reading.percent == 0 { batteries[slot]=nil }
        }
        state.batteries=batteries;state.observedQueries.insert(Command.battery)
        return true
    }
    private func valid(_ id:UInt16,_ value:[UInt8]) -> Bool {
        guard allowedConfigs.contains(id),let model else { return false }
        switch id {
        case 2:
            guard let rows=XiaomiProtocol.gestures(value) else { return false }
            return observedGestureRows.isSubset(of:rows.keys)
        case 3,4,47:return value.count == 1 && value[0] <= 1
        case 7:return value.count == 1 // Unknown preset IDs remain visible but cannot be written.
        case 9:return value.count == 2 && value[0] <= 1 && value[1] <= 3 && (value[0] == 0 || value[1] != 0)
        case 11:
            guard let mode=XiaomiProtocol.noise(value,options:model.noiseOptions),!model.noiseOptions.isEmpty else { return false }
            // Off can retain the last ANC level (00 13 in redmi_buds_control).
            if profile == .redmi8pro { return value[1] <= (mode == .transparency ? 2 : 19) }
            return true
        case 12:return value.count == 1 && value[0] & 0xF0 == 0
        case 29:
            // The 8 Pro also reports the surround flag (bit 4).
            let reserved:UInt8=profile == .redmi8pro ? 0xE0 : 0xF0
            return value.count == 1 && value[0] & reserved == 0
        case 30:return value.count == 1 // Preference bits outside bit 0 are retained, not interpreted.
        case 55:return XiaomiProtocol.customEQ(value) != nil
        default:return false
        }
    }
    @discardableResult private func apply(_ id:UInt16,_ value:[UInt8]) -> Bool {
        guard valid(id,value),let model else { return false }
        configs[id]=value;unavailable.remove(id)
        switch id {
        case 11:
            state.noise=XiaomiProtocol.noise(value,options:model.noiseOptions)
            if let mode=state.noise { noiseStrengths[mode]=value[1] }
            noiseRevision &+= 1;state.observedQueries.insert(Command.noise)
        case 7:state.eq=value[0];state.observedQueries.insert(Command.equalizer)
        case 9:observedFind=true
        case 3:state.switches[0x12]=value[0] == 1;state.observedQueries.insert(Command.switches)
        case 4:state.switches[0x11]=value[0] == 1;state.observedQueries.insert(Command.switches)
        case 47:state.switches[6]=value[0] == 1;state.observedQueries.insert(Command.switches)
        case 29:state.spatial=value[0] & 1 == 0 ? 0 : value[0] & 8 != 0 ? 2 : 1;state.observedQueries.insert(Command.spatial)
        case 30:
            // The spatial on/off byte is read from 0x001E; the matching write is
            // 0x001D. Bit 0 is the switch, the other bits are retained preferences.
            state.switches[0x1B]=value[0] & 1 != 0;state.observedQueries.insert(Command.switches)
        case 12:
            state.placement[.left]=value[0] & 8 != 0 ? 3 : value[0] & 2 != 0 ? 4 : 1
            state.placement[.right]=value[0] & 4 != 0 ? 3 : value[0] & 1 != 0 ? 4 : 1
            state.observedQueries.insert(Command.wear)
        case 55:
            if var entry=XiaomiProtocol.customEQ(value) { entry.selected=state.eq == 10;state.customEQ=[entry];state.observedQueries.insert(Command.customEQ) }
        case 2:
            // Do not let a partial refresh or notification shrink the next whole-table write.
            if profile?.writesWholeGestureTable == true,let rows=XiaomiProtocol.gestures(value) {
                observedGestureRows=Set(rows.keys)
            }
            state.gestures=XiaomiProtocol.gestureEntries(value,model:model)
            state.observedQueries.insert(Command.gestures)
        default:break
        }
        onChange?();return true
    }
    private func configValue(_ id:UInt16,optional:Bool,type:UInt8?=nil) async throws -> [UInt8] {
        let frame=try await request(0xF3,[UInt8(id >> 8),UInt8(truncatingIfNeeded:id)],optional:optional,type:type)
        guard let rows=XiaomiProtocol.records(frame.payload,idBytes:2),rows.count == 1,
              let value=rows[id] else { throw ProtocolError.invalidPayload }
        return value
    }
    private func redmiSpatialValue() async throws -> [UInt8] {
        // Pin the first supported path for this connection. A failed verification
        // must never switch to an echo of our write on another register.
        if let path=redmiSpatialPath {
            return try await configValue(path.readID,optional:true,type:path.type)
        }
        let token=generation
        for path in SpatialPath.allCases {
            do {
                let value=try await configValue(path.readID,optional:true,type:path.type)
                guard valid(29,value) else { throw ProtocolError.invalidPayload }
                redmiSpatialPath=path
                onDiagnostic?("Redmi spatial read \(path.readID), target \(path.type & 7)")
                return value
            } catch let error as ProtocolError {
                try check(token)
                guard path != .legacy else { throw error }
                switch error {
                case .timeout(0),.rejected,.invalidPayload:continue
                default:throw error
                }
            }
        }
        throw ProtocolError.unsupported
    }
    @discardableResult private func readConfig(_ id:UInt16,optional:Bool=false) async throws -> [UInt8] {
        guard allowedConfigs.contains(id),!optional || !unavailable.contains(id) else { throw ProtocolError.unsupported }
        let token=generation
        do {
            // A lost find readback must retire its sequence, not the channel needed to stop ringing.
            let value = profile == .redmi8pro && id == 29
                ? try await redmiSpatialValue()
                : try await configValue(id,optional:optional || id == 9)
            guard apply(id,value) else { throw ProtocolError.invalidPayload }
            return value
        } catch {
            if active,generation == token {
                // A timeout or a malformed reply can recover on the next refresh.
                if optional,case ProtocolError.rejected = error { unavailable.insert(id) }
                if configs.removeValue(forKey:id) != nil { onChange?() }
            }
            throw error
        }
    }
    private func readWear(optional:Bool=false) async throws -> Bool {
        guard model?.function["xiaomiWearDetection"].enabled == true,!wearUnavailable else { throw ProtocolError.unsupported }
        do {
            let frame=try await request(9,[0,0,4,0],optional:optional)
            guard let fields=XiaomiProtocol.records(frame.payload,idBytes:1),let bytes=fields[10],bytes.count == 1,bytes[0] <= 1 else { throw ProtocolError.invalidPayload }
            let enabled=bytes[0] == 0;state.switches[4]=enabled;state.observedQueries.insert(Command.switches);onChange?();return enabled
        } catch {
            if active {
                if optional,case ProtocolError.rejected = error { wearUnavailable=true }
                if state.switches.removeValue(forKey:4) != nil { onChange?() }
            }
            throw error
        }
    }
    private func notification(_ frame:XiaomiFrame) {
        guard active,frame.isRequest,(identified || profile == .redmi6lite || profile == .clip),authentication.machine == nil else { return }
        if frame.opcode == 0xF4,let records=XiaomiProtocol.records(frame.payload,idBytes:2) {
            for (id,value) in records {
                // The 4 Pro can push a stored strength while ANC is off.
                if profile == .redmi4pro { continue }
                if profile == .redmi8pro, id == 29 || id == 30 {
                    if id == redmiSpatialPath?.readID { apply(29,value) }
                } else { apply(id,value) }
            }
        } else if frame.opcode == 0x0E,let records=XiaomiProtocol.records(frame.payload,idBytes:1) {
            let batteryID:UInt16=profile == .clip ? 4 : 0
            if let bytes=records[batteryID],applyBattery(bytes) { onChange?() }
            // A one-byte noise notification cannot distinguish light/medium/deep,
            // so it is ignored for a model whose modes carry an ANC level. Those
            // profiles confirm noise from the config readback instead.
            if profile != .clip,profile != .redmi4pro,let noise=records[4],noise.count == 1,
               let mode=[UInt8(0):NoiseMode.off,1:.anc,2:.transparency][noise[0]],
               model?.noiseOptions.contains(where:{ $0.mode == mode && $0.writeBytes.count < 2 }) == true {
                state.noise=mode;noiseRevision &+= 1;onChange?()
            }
        }
    }
    func initialize() async {
        guard ready else { return };let token=generation
        await refresh()
        guard ready,generation == token else { return }
        poll?.cancel();poll=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(self?.interactive == true ? 12 : 45)) } catch { return }
                guard let self,self.ready,self.generation == token else { return };await self.refresh(automatic:true)
            }
        }
    }
    func refresh() async { await refresh(automatic:false) }
    // Only poll responsive settings. An explicit refresh can retry optional
    // requests without spending a sequence number every time the timer fires.
    func refresh(automatic:Bool) async {
        guard ready else { return };let token=generation
        do {
            try await operations.acquire();defer { operations.release() };try check(token)
            try await readInfo()
            if profile == .redmi4pro { _ = try await readRedmi4Noise();return }
            for id in allowedConfigs.sorted() where !unavailable.contains(id) && (!automatic || configs[id] != nil) {
                try check(token);_ = try? await readConfig(id,optional:true)
            }
            if !wearUnavailable, !automatic || state.switches[4] != nil { _ = try? await readWear(optional:true) }
        } catch { if generation == token { close();onClose?(error.localizedDescription) } }
    }
    var availableFeatures:[FeatureDefinition] {
        var result:[FeatureDefinition]=[]
        if state.switches[4] != nil { result.append(FeatureDefinition("wear",4)) }
        if configs[4] != nil { result.append(FeatureDefinition("dual",0x11)) }
        // Verified Buds 4 Pro switches. Auto answer is config 0x0003; the spatial
        // on/off byte is read from 0x001E and written through 0x001D. Only models
        // that declare those config IDs can ever observe them.
        if configs[3] != nil { result.append(FeatureDefinition("autoAnswer",0x12)) }
        if configs[30] != nil { result.append(FeatureDefinition("spatialSound",0x1B)) }
        return result
    }
    func canQuery(_ command:UInt16) -> Bool {
        if [Command.battery,Command.firmware,Command.product].contains(command) { return profile != nil }
        return [Command.noise:UInt16(11),Command.equalizer:7,Command.customEQ:55,Command.gestures:2,Command.spatial:29,Command.wear:12][command].map(allowedConfigs.contains) ?? (command == Command.switches && (!availableFeatures.isEmpty || allowedConfigs.contains(47)))
    }
    func canWrite(_ command:UInt16,reading:UInt16?=nil) -> Bool {
        guard ready,profile?.controls == true else { return false }
        let read:UInt16
        switch command {
        case Command.setNoise:guard model?.noiseOptions.isEmpty == false,configs[11] != nil || profile == .redmi6lite else { return false };read=Command.noise
        case Command.setEQ:guard configs[7] != nil else { return false };read=Command.equalizer
        case Command.setCustomEQ:guard state.eq == 10,configs[55] != nil else { return false };read=Command.customEQ
        case Command.setGestures:guard configs[2] != nil else { return false };read=Command.gestures
        case Command.setSpatial:guard configs[29] != nil else { return false };read=Command.spatial
        case Command.setSwitch:
            guard state.switches[4] != nil || configs[4] != nil || configs[3] != nil || configs[30] != nil || configs[47] != nil else { return false }
            read=Command.switches
        case Command.find:
            guard model?.function["findDevice"].enabled == true else { return false }
            if profile?.confirmsFindByReadback == true, configs[9] == nil || configs[12] == nil { return false }
            read=Command.wear
        default:return false
        }
        return reading == nil || reading == read
    }
    private func writeRedmiSpatial(_ payload:[UInt8]) async throws {
        guard let path=redmiSpatialPath else { throw ProtocolError.unsupported }
        do {
            _ = try await request(0xF2,payload,optional:true,type:path.type)
            onDiagnostic?("Redmi spatial write acknowledged")
        } catch ProtocolError.timeout(0) {
            // No ACK on some firmware. Only a new matching F3 can confirm it.
            onDiagnostic?("Redmi spatial write acknowledgement missing")
        } catch ProtocolError.rejected(let status) {
            onDiagnostic?("Redmi spatial write rejected, status \(status)")
            throw ProtocolError.rejected(status)
        }
    }
    private func writeConfig(_ id:UInt16,_ value:[UInt8],readbackID:UInt16?=nil,confirm:([UInt8]) -> Bool) async throws -> WriteOutcome {
        let token=generation
        let payload=try XiaomiProtocol.config(id,value)
        let redmiSpatial=profile == .redmi8pro && id == 29
        if redmiSpatial { try await writeRedmiSpatial(payload) }
        else { try await send(0xF2,payload) }
        for attempt in 0..<3 {
            try check(token)
            do {
                let actual=try await readConfig(readbackID ?? id)
                if confirm(actual) { return .confirmed }
            } catch ProtocolError.timeout(0) where redmiSpatial && attempt < 2 {
                try check(token)
                onDiagnostic?("Redmi spatial read timed out")
            }
            if attempt < 2 {
                // Keep the fast retry. Allow a slow 8 Pro spatial change to settle before the final read.
                let lateSpatialRead = redmiSpatial && attempt == 1
                try await Task.sleep(for:.milliseconds(lateSpatialRead ? 1500 : 120))
            }
        }
        throw ProtocolError.readbackMismatch
    }
    // Redmi Buds 4 Pro 2.0.2.2 (xiaomi-buds-app-mac PR 4): run-info
    // field 09 is the actual mode. Config 0B is a stored strength, not a
    // reliable indication of whether ANC is active. Never use config 25.
    private func readRedmi4Noise() async throws -> NoiseMode {
        guard profile == .redmi4pro, identified,let model else { throw ProtocolError.unsupported }
        let frame=try await request(9,[255,255,255,255])
        guard let run=XiaomiProtocol.records(frame.payload,idBytes:1)?[9],
              run.count == 1,run[0] <= 2 else { throw ProtocolError.invalidPayload }
        let pair=try await configValue(11,optional:false)
        guard pair.count == 2, pair[0] <= 2, pair[1] <= (pair[0] == 2 ? 2 : 3),
              run[0] != 1 || pair[0] == 1,
              let mode=XiaomiProtocol.noise([run[0],pair[1]],options:model.noiseOptions)
        else { throw ProtocolError.invalidPayload }
        configs[11]=pair
        state.noise=mode
        state.observedQueries.insert(Command.noise)
        onChange?()
        return mode
    }

    private func setRedmi4Noise(_ mode:NoiseMode) async throws -> WriteOutcome {
        guard let target=model?.noiseOptions.first(where:{ $0.mode == mode })?.writeBytes,
              let code=target.first else { throw ProtocolError.unsupported }
        let token=generation
        do {
            let previous=try await readRedmi4Noise()
            if previous == mode { return .confirmed }
            if previous.group != .anc && previous != .adaptive || code != 1 {
                try await send(8,[2,4,code])
            }
            if code == 1 {
                try await send(0xF2,XiaomiProtocol.config(11,target))
            }
            for attempt in 0..<3 {
                if attempt > 0 { try await Task.sleep(for:.milliseconds(150)) }
                try check(token)
                if try await readRedmi4Noise() == mode { return .confirmed }
            }
            throw ProtocolError.readbackMismatch
        } catch {
            if generation == token, (error as? ProtocolError) != .readbackMismatch {
                configs[11]=nil;state.noise=nil;state.observedQueries.remove(Command.noise);onChange?()
            }
            throw error
        }
    }

    func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome {
        guard canWrite(Command.setNoise) else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        if profile == .redmi4pro { return try await setRedmi4Noise(mode) }
        if profile != .redmi6lite { _ = try await readConfig(11) }
        if profile?.noiseWriteByConfig == true {
            // The verified Buds 4 Pro layout writes config 0x000B with the two
            // declared bytes, so light/medium/deep are part of the same write.
            guard let model,let option=model.noiseOptions.first(where:{$0.mode == mode}),option.writeBytes.count == 2 else { throw ProtocolError.unsupported }
            return try await writeConfig(11,option.writeBytes,confirm:{ XiaomiProtocol.noise($0,options:model.noiseOptions) == mode })
        }
        guard let code=[NoiseMode.off:UInt8(0),.anc:1,.transparency:2][mode] else { throw ProtocolError.unsupported }
        if profile == .redmi8pro {
            // C0/F2 is captured on the Mac endpoint. Retain an observed strength
            // for the target mode; zero is the documented first level/preset.
            let value:[UInt8]=[code,mode == .off ? 0 : noiseStrengths[mode] ?? 0]
            return try await writeConfig(11,value,confirm:{ mode == .off ? $0.first == 0 : $0 == value })
        }
        let revision=noiseRevision
        try await send(8,[2,4,code])
        if profile == .redmi6lite {
            let deadline=Date().addingTimeInterval(2)
            repeat {
                try check(token)
                if noiseRevision != revision,state.noise == mode { return .confirmed }
                try await Task.sleep(for:.milliseconds(30))
            } while Date() < deadline
        } else {
            for attempt in 0..<3 {
                if XiaomiProtocol.noise(try await readConfig(11)) == mode { return .confirmed }
                if attempt < 2 { try await Task.sleep(for:.milliseconds(120)) }
            }
        }
        throw ProtocolError.readbackMismatch
    }
    func setEQ(_ id:UInt8) async throws -> WriteOutcome {
        guard canWrite(Command.setEQ),model?.presets.contains(where:{$0.id == id}) == true || id == 10 && !state.customEQ.isEmpty else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        _ = try await readConfig(7)
        return try await writeConfig(7,[id],confirm:{ $0 == [id] })
    }
    func setFeature(_ feature:FeatureDefinition,enabled:Bool) async throws -> WriteOutcome {
        guard canWrite(Command.setSwitch),availableFeatures.contains(feature) || feature == FeatureDefinition("game",6) && configs[47] != nil else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        if feature.switchID == 4 {
            _ = try await readWear();try await send(8,[2,6,enabled ? 0 : 1])
            guard try await readWear() == enabled else { throw ProtocolError.readbackMismatch };return .confirmed
        }
        if feature.switchID == 0x1B {
            // Write the retained preference byte to 0x001D and confirm it from the
            // readable mirror 0x001E; bit 0 is the switch.
            let current=try await readConfig(30)
            let next:UInt8=(current[0] & ~UInt8(1)) | (enabled ? 1 : 0)
            return try await writeConfig(29,[next],readbackID:30,confirm:{ $0 == [next] })
        }
        let id:UInt16
        switch feature.switchID {
        case 6: id=47
        case 0x12: id=3
        default: id=4
        }
        _ = try await readConfig(id)
        return try await writeConfig(id,[enabled ? 1 : 0],confirm:{ $0 == [enabled ? 1 : 0] })
    }
    func setSpatial(_ mode:UInt8) async throws -> WriteOutcome {
        guard canWrite(Command.setSpatial),model?.spatialModes.contains(mode) == true else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        let modeBits:UInt8=0x09 // enabled and head tracking
        let current=try await readConfig(29)[0]
        // Only seed an empty mirror when enabling. Preserve all nonzero
        // preferences and the single-register behavior used by EncoDeck.
        let useDefault = current == 0 && mode != 0 && redmiSpatialPath == .mirror
        let preferences:UInt8=useDefault ? 2 : current & ~modeBits
        let value=preferences | (mode == 0 ? 0 : mode == 1 ? 1 : modeBits)
        return try await writeConfig(29,[value]) { actual in
            guard profile == .redmi8pro else { return actual == [value] }
            // EncoDeck #23: firmware can change preference and surround bits during a mode switch.
            let changed=value ^ actual[0]
            onDiagnostic?("Redmi spatial requested \(mode), enabled \(actual[0] & 1 != 0), tracking \(actual[0] & 8 != 0), preferences changed \(changed & ~modeBits != 0)")
            return changed & modeBits == 0
        }
    }
    func saveEQ(_ entry:CustomEQEntry) async throws -> WriteOutcome {
        guard canWrite(Command.setCustomEQ) else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        guard try await readConfig(7) == [10],let current=XiaomiProtocol.customEQ(try await readConfig(55)),
              entry.id == 10,entry.minimum == current.minimum,entry.maximum == current.maximum,
              entry.frequencies == current.frequencies else { throw ProtocolError.unsupported }
        let outcome=try await writeConfig(55,XiaomiProtocol.customEQWrite(entry),confirm:{ bytes in
            guard bytes[1] == 10,let actual=XiaomiProtocol.customEQ(bytes) else { return false }
            return actual.frequencies == entry.frequencies && actual.gains == entry.gains
        })
        guard try await readConfig(7) == [10] else { throw ProtocolError.readbackMismatch };return outcome
    }
    func gestureActions(_ entry:GestureEntry) -> [UInt8] {
        guard canWrite(Command.setGestures),let wire=XiaomiProtocol.gestureType(entry.gesture),let rows=configs[2].flatMap(XiaomiProtocol.gestures),rows[wire] != nil else { return [] }
        let allowed=model?.function["xiaomiGestureActions"][String(wire)].elements.compactMap { $0.int.flatMap(UInt8.init(exactly:)) } ?? []
        return XiaomiProtocol.actionToWire.keys.sorted().filter { allowed.contains(XiaomiProtocol.actionToWire[$0]!) }
    }
    func setGesture(_ entry:GestureEntry,action:UInt8) async throws -> WriteOutcome {
        guard entry.mode == 1,(1...2).contains(entry.side),gestureActions(entry).contains(action),let type=XiaomiProtocol.gestureType(entry.gesture),let value=XiaomiProtocol.actionToWire[action] else { throw ProtocolError.unsupported }
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        guard var expected=XiaomiProtocol.gestures(try await readConfig(2)),var pair=expected[type] else { throw ProtocolError.invalidPayload }
        pair[Int(entry.side-1)]=value;expected[type]=pair
        if profile?.writesWholeGestureTable == true {
            // The verified Buds 4 Pro firmware replaces the whole triple table, so
            // every reported row is sent back and unassigned sides stay 0xFF.
            let table=expected.sorted { $0.key < $1.key }.flatMap { [$0.key]+$0.value }
            return try await writeConfig(2,table,confirm:{ XiaomiProtocol.gestures($0) == expected })
        }
        let update:[UInt8]=[type,entry.side == 1 ? value : 255,entry.side == 2 ? value : 255]
        return try await writeConfig(2,update,confirm:{ XiaomiProtocol.gestures($0) == expected })
    }
    var canStopFinding:Bool {
        ready && profile?.controls == true && model?.function["findDevice"].enabled == true &&
            (profile?.confirmsFindByReadback != true || observedFind)
    }
    func find(_ enabled:Bool) async throws -> WriteOutcome {
        let token=generation;try await operations.acquire();defer { operations.release() };try check(token)
        if enabled {
            guard canWrite(Command.find),try await readConfig(12)[0] & 12 == 0 else { throw ProtocolError.unsupported }
        } else if !canStopFinding { throw ProtocolError.unsupported }
        let value:[UInt8]=[enabled ? 1 : 0,3]
        guard profile?.confirmsFindByReadback == true else {
            try await send(0xF2,XiaomiProtocol.config(9,value))
            return .sent
        }
        // Starting requires both ears. A stopped device may clear the target mask.
        return try await writeConfig(9,value,confirm:{ $0 == value || (!enabled && $0 == [0,0]) })
    }
    func close() {
        active=false;ready=false;identified=false;generation=UUID();poll?.cancel();poll=nil
        channel.close();authentication.machine=nil;authentication.failure=nil
        observedGestureRows=[];observedFind=false
        redmiSpatialPath=nil
        configs=[:];unavailable=[];retiredSequences=[];noiseStrengths=[:];wearUnavailable=false;state=DeviceState();onChange?()
    }
}
