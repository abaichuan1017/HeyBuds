// Per-brand sessions ported from OppoPodsManager (GPL-3.0-or-later).
// Command.* values below are shared UI capability keys; only BrandFrameCodec
// produces wire packets. No OPPO framing or handshake reaches another brand.
import Foundation
import HeyBudsProtocol

@MainActor final class BrandSession {
    private(set) var state=DeviceState()
    private(set) var model:DeviceModel
    private(set) var ready=false
    var onChange:(()->Void)?
    var onClose:((String?)->Void)?
    var onDiagnostic:((String)->Void)?
    var interactive=false
    let transport:EarbudTransport
    let family:EarbudFamily
    private let catalog:ModelCatalog
    private let name:String
    private var codec:BrandFrameCodec
    private var bes = W830Codec()
    private var vivoGATT: Bool { family == .vivo && transport.serviceUUID == BLEControlProfile.vivoTWS5.service }
    // GATT replies have no request ID. Once a query times out, no later
    // response on that connection can safely establish that field again.
    private var retiredVivoQueries = Set<UInt16>()
    private static let vivoQueries: [UInt16: UInt16] = [
        0x0207: Command.battery, 0x0230: Command.noise, 0x0249: Command.hosts
    ]

    private func retireVivoQuery(_ opcode: UInt16) {
        guard let field = Self.vivoQueries[opcode] else { return }
        retiredVivoQueries.insert(field)
        state.observedQueries.remove(field)
        switch field {
        case Command.battery: state.batteries.removeAll()
        case Command.noise: state.noise = nil
        case Command.hosts: state.hosts.removeAll()
        default: break
        }
        onChange?()
    }

    private var connected = false
    private var freeProHandshake = false
    private let gate=RequestGate()
    private var generation=UUID()
    private var poll:Task<Void,Never>?
    private struct Pending {
        let accepts:(BrandFrame)->Bool
        let exchange:AsyncExchange<BrandFrame>
    }
    private var pending:Pending?
    private var spatialScene:UInt8?
    // Preserve the last W830 level for re-entry without presenting it as a
    // current reading when the headset omits the level.
    private var lastW830Ambient:Int?
    private var sequence:UInt8=0x90
    private let localHostAddress:[UInt8]?
    private var learning = false
    private var exactListeningReport = false
    convenience init(learning service: LocalService, transport: EarbudTransport, catalog: ModelCatalog) throws {
        guard service == .gaia || service == .edifier, let family = service.family,
              transport.serviceUUID == service.uuid else { throw ProtocolError.unsupported }
        self.init(transport: transport, name: "", catalog: catalog, family: family, overrideID: nil)
        learning = true
        model = .localDecoder(service)
        codec.requireGAIA4 = true
    }
    init(transport:EarbudTransport,name:String,catalog:ModelCatalog,family:EarbudFamily,overrideID:String?,localHostAddress:[UInt8]?=nil) {
        self.transport=transport;self.name=name;self.catalog=catalog;self.family=family;self.localHostAddress=localHostAddress
        model=Self.resolveModel(catalog:catalog,family:family,name:name,productID:nil,override:overrideID)
        codec=BrandFrameCodec(family:family,gaiaVersion:UInt8(model.raw["gaiaVersion"].int ?? 4),mbb:model.isWingcloud)
    }
    private static func resolveModel(catalog:ModelCatalog,family:EarbudFamily,name:String,productID:String?,override:String?) -> DeviceModel {
        let named = catalog.model(productID:nil,name:name)
        if let named, named.raw["exactIdentity"].enabled {
            return named.family == family ? named : .readOnly(name:name,family:family)
        }
        if family == .edifier && (named == nil || named?.id == "edifier:EDIFIER") { return .readOnly(name:name,family:family) }
        if let match=catalog.model(productID:productID,name:name,override:override), !match.raw["exactIdentity"].enabled {
            return match.family == family ? match : .readOnly(name:name,family:family)
        }
        if productID != nil { return .readOnly(name:name,family:family) }
        return catalog.models.first { $0.family == family && $0.raw["familyOnly"].enabled }
            ?? .readOnly(name:name,family:family)
    }
    func open() async throws {
        guard !connected else { throw ProtocolError.unsupported }
        let token=generation
        if let named = catalog.model(productID:nil,name:name), named.raw["exactIdentity"].enabled, named.family != family {
            throw ProtocolError.unsupported
        }
        if model.id == "vivo:194" && !vivoGATT && transport.serviceUUID?.uppercased() != family.serviceUUID {
            throw ProtocolError.unsupported
        }
        if model.raw["exactIdentity"].enabled && transport.serviceUUID?.uppercased() != family.serviceUUID {
            throw ProtocolError.unsupported
        }
        if vivoGATT && (EarbudFamily.normalize(name) != "vivotws5" || model.id != "vivo:194") { throw ProtocolError.unsupported }
        connected = true
        defer {
            // Retire the callback even if the caller retries after a failed probe.
            if generation == token && !ready { close() }
        }
        transport.onEvent={ [weak self] event in
            guard let self,self.generation == token else { return }
            switch event { case .data(let data):self.receive(data);case .closed(let reason):self.close();self.onClose?(reason) }
        }
        try await transport.open()
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        switch family {
        case .vivo:
            let handshake=try await request(0x0300)
            guard handshake.payload.isEmpty || handshake.payload.first == 0 else { throw ProtocolError.invalidPayload }
            if !learning && !vivoGATT { for c in UInt16(0x0202)...0x0206 { try await send(c) } }
            try await read(Command.battery)
        case .huawei:
            guard model.raw["route"].text != nil else { throw ProtocolError.unsupported }
            if model.isWingcloud {
                // Periodic battery envelopes only. The documented 0107 handshake
                // contains another unit's identity and cannot be replayed safely.
                for _ in 0..<180 where state.batteries.isEmpty {
                    try await Task.sleep(for:.milliseconds(100))
                    guard generation == token else { throw ProtocolError.disconnected }
                }
                guard !state.batteries.isEmpty else { throw ProtocolError.timeout(0x0127) }
                break
            }
            if model.raw["sourceCapabilities"]["SupportsRfcommBattery"].enabled { _ = try? await read(Command.battery) }
            guard generation == token else { throw ProtocolError.disconnected }
            if state.observedQueries.isEmpty,model.raw["sourceCapabilities"]["SupportsAncStateReadback"].enabled { _ = try? await read(Command.noise) }
            guard !state.observedQueries.isEmpty else { throw ProtocolError.invalidPayload }
        case .edifier:
            if model.isFreePro {
                let response = try await request(0xD8)
                guard response.payload.count == 21 else { throw ProtocolError.invalidPayload }
                freeProHandshake = true
            }
            _ = try? await read(Command.battery)
            guard generation == token else { throw ProtocolError.disconnected }
            if state.observedQueries.isEmpty,canQuery(Command.noise) { _ = try? await read(Command.noise) }
            guard !state.observedQueries.isEmpty else { throw ProtocolError.invalidPayload }
        case .xiaomi:
            // Preserve upstream's optional challenge probe and its documented frame layout.
            let random=(0..<16).map { _ in UInt8.random(in:0...255) }
            if let response=try? await request(2,payload:[1]+random,sequence:0x50,timeout:1.2,accepts:{$0.payload.count == 17}),
               Array(response.payload.dropFirst()) == (try XiaomiAuth.response(random)) {
                try await send(0x51,payload:[3,1],sequence:0,kind:4)
            }
            try await read(Command.battery)
        default:throw ProtocolError.unsupported
        }
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        guard !state.observedQueries.isEmpty else { throw ProtocolError.invalidPayload }
        ready=true;onChange?()
    }
    func initialize() async {
        let token = generation
        await refresh()
        guard ready, generation == token, !Task.isCancelled else { return }
        poll=Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for:.seconds(self.interactive ? 15 : 45))
                guard !Task.isCancelled,self.ready,self.generation == token else { return }
                await self.refresh()
            }
        }
    }
    func refresh() async {
        guard ready else { return }
        let token=generation
        for command in [Command.battery,Command.noise,Command.equalizer,Command.spatial,Command.switches,Command.wear,Command.firmware,Command.hosts] where canQuery(command) {
            guard !Task.isCancelled,ready,generation == token else { return }
            _ = try? await read(command)
        }
        guard ready, generation == token else { return }
        let stale=state.batteries.filter { Date().timeIntervalSince($0.value.updatedAt) >= 120 }.map(\.key)
        for slot in stale { state.batteries[slot]=nil }
        if !stale.isEmpty { onChange?() }
    }
    var availableFeatures:[FeatureDefinition] {
        var features=model.features
        if model.function["hearingProtection"].enabled { features.append(FeatureDefinition("hearingProtection",0x70)) }
        return features
    }
    var gameFeature:FeatureDefinition? {
        (model.supportsGame || family == .xiaomi) && state.switches[6] != nil ? FeatureDefinition("game",6) : nil
    }
    var supportsSpatialAudio:Bool { !model.spatialModes.isEmpty && state.spatial != nil }
    func canQuery(_ command:UInt16) -> Bool {
        if vivoGATT { return Self.vivoQueries.values.contains(command) && !retiredVivoQueries.contains(command) }
        switch command {
        case Command.battery:return family != .huawei || model.raw["sourceCapabilities"]["SupportsRfcommBattery"].enabled
        case Command.noise:return !model.noiseOptions.isEmpty && (family != .huawei || model.raw["sourceCapabilities"]["SupportsAncStateReadback"].enabled)
        case Command.equalizer:return !model.presets.isEmpty || !model.customEQFrequencies.isEmpty
        case Command.customEQ:return !model.customEQFrequencies.isEmpty
        case Command.spatial:return !model.spatialModes.isEmpty
        case Command.switches:return !availableFeatures.isEmpty || model.supportsGame || family == .xiaomi
        case Command.hosts:return model.hasMultiDevice && !model.raw["switchOnly"].enabled
        case Command.wear,Command.firmware:return family == .vivo
        default:return false
        }
    }
    func canWrite(_ command:UInt16,reading:UInt16?) -> Bool {
        guard ready else { return false }
        if vivoGATT && command != Command.setNoise && command != Command.operateHost { return false }
        switch command {
        case Command.setNoise:return !model.noiseOptions.isEmpty && state.noise != nil
        case Command.setEQ:return (!model.presets.isEmpty || !state.customEQ.isEmpty) && state.eq != nil
        case Command.setSpatial:return supportsSpatialAudio
        case Command.setSwitch:return availableFeatures.contains(where:canSetFeature) || gameFeature != nil
        case Command.setCustomEQ:return !model.customEQFrequencies.isEmpty && state.observedQueries.contains(Command.customEQ)
        case Command.operateHost:return canQuery(Command.hosts) && state.observedQueries.contains(Command.hosts)
        case Command.find:return family == .vivo && model.function["findDevice"].enabled
        default:return false
        }
    }
    func canSetFeature(_ feature:FeatureDefinition) -> Bool {
        guard !vivoGATT,ready,state.switches[feature.switchID] != nil else { return false }
        if feature.key == "game" { return gameFeature == feature }
        // vivo has no confirmed readable dual-enable state. Do not claim a switch value from a host list.
        if family == .vivo,feature.key == "dual" { return false }
        return availableFeatures.contains(feature)
    }
    @discardableResult private func read(_ command:UInt16) async throws -> DeviceState {
        let token = generation
        var sample=DeviceState()
        switch family {
        case .vivo:
            switch command {
            case Command.battery:sample = try await readRequest(0x0207)
            case Command.noise:sample = try await readRequest(0x0230,payload:model.raw["gaiaVersion"].int == 3 ? [] : [0])
            case Command.equalizer:sample = try await readRequest(0x0218)
            case Command.spatial:sample = try await readRequest(0x0239)
            case Command.wear:sample = try await readRequest(0x020D)
            case Command.firmware:sample = try await readRequest(0x021C)
            case Command.hosts:sample = try await readRequest(0x0249)
            case Command.switches:
                if model.function["wearDetection"].enabled { _ = try? await readRequest(0x0203) }
                guard generation == token else { throw ProtocolError.disconnected }
                if model.supportsGame { _ = try? await readRequest(0x0251) }
                guard generation == token else { throw ProtocolError.disconnected }
                if model.function["hearingProtection"].enabled { _ = try? await readRequest(0x0252) }
            default:throw ProtocolError.unsupported
            }
        case .huawei:
            switch command {
            case Command.battery:sample = try await readRequest(0x0108,payload:[1,0,2,0,3,0])
            case Command.noise:
                sample = try await readRequest(0x2B2A,payload:model.isX10Pro || model.id == "honor:earbuds-s2" ? [1,0,2,0] : [1,0])
            case Command.equalizer,Command.customEQ:sample = try await readRequest(0x2B4A,payload:(UInt8(1)...8).flatMap { [$0,0] })
            case Command.switches:
                if model.function["wearDetection"].enabled { _ = try? await readRequest(0x2B11,payload:[1,0]) }
                guard generation == token else { throw ProtocolError.disconnected }
                if model.supportsGame { _ = try? await readRequest(0x2B6C,payload:[2,0]) }
                guard generation == token else { throw ProtocolError.disconnected }
                if model.hasMultiDevice { _ = try? await readRequest(model.dualQuery,payload:[1,0]) }
            case Command.hosts:
                try await collectHuaweiHosts();sample.hosts=state.hosts;sample.priorityAddress=state.priorityAddress;sample.observedQueries.insert(Command.hosts)
            default:throw ProtocolError.unsupported
            }
        case .edifier:
            let query: UInt16
            switch command {
            case Command.battery: query = 0xD0
            case Command.noise: query = 0xCC
            case Command.equalizer: query = 0xD5
            case Command.switches, Command.spatial: query = 8
            default: throw ProtocolError.unsupported
            }
            sample = try await readRequest(query)
        case .xiaomi:
            if command == Command.battery { sample = try await readRequest(2,payload:[255,255,255,255],sequence:0x0B,accepts:{$0.sequence == 0x0B && $0.payload.starts(with:[2,2,4,7])}) }
            else if command == Command.switches {
                let seq=nextSequence()
                sample = try await readRequest(0xF3,payload:[2,0,47],sequence:seq,accepts:{$0.command == 0xF3 && $0.sequence == seq && $0.payload.starts(with:[3,0,47])})
            } else { throw ProtocolError.unsupported }
        default:throw ProtocolError.unsupported
        }
        guard sample.observedQueries.contains(command) || command == Command.switches else { throw ProtocolError.invalidPayload }
        return sample
    }
    private func readRequest(_ command:UInt16,payload:[UInt8]=[],sequence:UInt8=0,allowReadOnlyNoise:Bool=false,accepts:((BrandFrame)->Bool)?=nil) async throws -> DeviceState {
        let frame=try await request(command,payload:payload,sequence:sequence,accepts:accepts)
        // Do not confirm a preset using a custom EQ that the catalog groups
        // under the same display name. Require the literal device value.
        if learning, family == .vivo, command == 0x0218 {
            guard frame.payload.count >= 2, frame.payload[0] == 0, frame.payload[1] < 6 else { throw ProtocolError.unsupported }
        }
        if learning, exactLocalNoise(frame) == false {
            exactListeningReport = false
            guard allowReadOnlyNoise else { throw ProtocolError.invalidPayload }
        }
        var sample=DeviceState()
        guard BrandState.apply(frame,model:model,to:&sample,vivoGATT:vivoGATT) else { throw ProtocolError.invalidPayload }
        return sample
    }
    private func encode(_ frame: BrandFrame) throws -> Data {
        if vivoGATT { return BrandFrameCodec.vivoPacket(frame) }
        if model.isW830 { return try W830Codec.encode(frame) }
        return try codec.encode(frame)
    }
    private func nextSequence() -> UInt8 { let s=sequence;sequence=sequence == 255 ? 0x90 : sequence+1;return s }
    private func request(_ command:UInt16,payload:[UInt8]=[],sequence:UInt8=0,timeout:Double=2,accepts:((BrandFrame)->Bool)?=nil) async throws -> BrandFrame {
        let token=generation
        try await gate.acquire();defer { gate.release() }
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        if vivoGATT, let field = Self.vivoQueries[command], !canQuery(field) { throw ProtocolError.unsupported }
        let exchange=AsyncExchange<BrandFrame>()
        let bytes=try encode(BrandFrame(command,payload,sequence:sequence))
        let expected=family == .vivo ? command | 0x8000 : command
        let next=Pending(accepts:accepts ?? { $0.command == expected },exchange:exchange)
        defer { if pending?.exchange === exchange { pending=nil } }
        let reply: BrandFrame
        do {
            reply = try await exchange.run(timeout:timeout,timeoutError:ProtocolError.timeout(command),abortSend:{ [weak self] in
                guard let self, generation == token else { return }
                close();onClose?("Bluetooth write did not complete")
            },send:{ [weak self] in
                guard let self, generation == token else { throw ProtocolError.disconnected }
                try await transport.sendRequest(bytes) { self.pending = next }
            })
        } catch {
            if vivoGATT, generation == token, pending?.exchange === exchange,
               (error as? ProtocolError) == .timeout(command) || error is CancellationError {
                retireVivoQuery(command)
            }
            throw error
        }
        guard generation == token else { throw ProtocolError.disconnected }
        return reply
    }
    private func send(_ command:UInt16,payload:[UInt8]=[],sequence:UInt8=0,kind:UInt8=0xC4) async throws {
        let token=generation
        try await gate.acquire();defer { gate.release() };try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        if vivoGATT {
            let field: UInt16 = command == 0x0130 ? Command.noise : Command.hosts
            guard command == 0x0130 || command == 0x014A, canQuery(field) else { throw ProtocolError.unsupported }
        }
        try await transport.send(try encode(BrandFrame(command,payload,sequence:sequence,kind:kind)))
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
    }
    private func receive(_ data:Data) {
        let frames = vivoGATT ? BrandFrameCodec.vivoNotification(data) : model.isW830 ? bes.feed(data) : codec.feed(data)
        for frame in frames {
            if vivoGATT, let field = Self.vivoQueries[frame.command & 0x7FFF], !canQuery(field) { continue }
            if model.isFreePro && !freeProHandshake && frame.command != 0xD8 { continue }
            if model.id == "huawei:FreeBuds5I", frame.command == 0x0A0E,
               let fields = BrandFrameCodec.tlv(frame.payload), fields[1] != nil, fields[2] == nil, fields[127] == nil {
                respondToDevice(0x0A0E)
                continue
            }
            onDiagnostic?(String(format:"%@ RX %04X, %d bytes",family.rawValue,frame.command,frame.payload.count))
            if let p=pending,p.accepts(frame) {
                if learning, exactLocalNoise(frame) == true { exactListeningReport = true }
                if family == .vivo,let status=frame.payload.first,status != 0 { p.exchange.receive(.failure(ProtocolError.rejected(status))) }
                else { p.exchange.receive(.success(frame)) }
            }
            // Huawei lists are published once, after the entire response and write complete.
            if family == .huawei,frame.command == 0x2B31 { continue }
            if learning, exactLocalNoise(frame) == false {
                exactListeningReport = false
                if family == .edifier { continue }
            }
            let accepted = BrandState.apply(frame,model:model,to:&state,vivoGATT:vivoGATT)
            if accepted, model.isW830, frame.command == 0xCC, let level = state.edifierAmbient {
                lastW830Ambient = level
            }
            if accepted, family == .vivo,frame.command == 0x8239 {
                spatialScene = frame.payload.count >= 3 ? frame.payload[2] : nil
            }
            if family == .vivo,frame.command == 0x8249 {
                state.hosts=state.hosts.map { host in var value=host;if value.address == localHostAddress { value.flags |= 1 };return value }
            }
            if !learning,family == .vivo,frame.command == 0x8509 {
                let c=Calendar.current.dateComponents([.year,.month,.day,.hour,.minute,.second],from:Date())
                let year=c.year ?? 0
                let payload=[year/100,year%100,c.month ?? 1,c.day ?? 1,c.hour ?? 0,c.minute ?? 0,c.second ?? 0].map { UInt8(clamping:$0) }
                let token = generation
                Task { [weak self] in
                    guard let self, generation == token else { return }
                    try? await send(0x0509,payload:payload)
                }
            }
            onChange?()
        }
    }
    // The peripheral can request a reply while a status read owns the request gate.
    // Transport writes are serialized independently, so this cannot deadlock the read.
    private func respondToDevice(_ command: UInt16) {
        let token = generation
        Task { [weak self] in
            guard let self, self.generation == token else { return }
            try? await self.transport.send(self.encode(BrandFrame(command,[2,1,0])))
        }
    }
    private func collectHuaweiHosts() async throws {
        let token=generation
        var rows:[Int:RemoteHost]=[:]
        var expected:Int?
        var inconsistent=false
        _ = try await request(0x2B31,payload:[1,0],accepts:{ frame in
            guard frame.command == 0x2B31,!inconsistent,let row=BrandState.huaweiHost(frame.payload) else { return false }
            guard expected == nil || expected == row.count else {
                inconsistent=true
                return true
            }
            expected=row.count
            if let host=row.host {
                if let previous=rows[row.index],previous.id != host.id {
                    inconsistent=true
                    return true
                }
                rows[row.index]=host
            }
            // More rows can arrive between the first complete list and write completion.
            inconsistent=rows.count > row.count
            return rows.count >= row.count
        })
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        guard !inconsistent,rows.count == expected else { throw ProtocolError.invalidPayload }
        let hosts=rows.sorted { $0.key < $1.key }.map(\.value)
        guard Set(hosts.map(\.id)).count == hosts.count else { throw ProtocolError.invalidPayload }
        state.hosts=hosts.map { host in
            var value=host
            if value.address == localHostAddress { value.flags |= 1 }
            return value
        }
        state.priorityAddress=hosts.first(where:{$0.preferred})?.address
        state.observedQueries.insert(Command.hosts)
        onChange?()
    }
    private func confirmedWrite(command:UInt16,payload:[UInt8],read:UInt16,matches:(DeviceState)->Bool) async throws -> WriteOutcome {
        let token=generation
        // These brand SET ACKs are not proof of applied state. Always query after sending.
        try await send(command,payload:payload)
        try await Task.sleep(for:.milliseconds(family == .vivo && command == 0x0130 ? 2600 : 250))
        let until=Date().addingTimeInterval(3)
        repeat {
            try Task.checkCancellation();guard ready,generation == token else { throw ProtocolError.disconnected }
            let sample:DeviceState
            if read == Command.switches && family != .xiaomi {
                let query:UInt16
                switch command {
                case 0x0103:query=0x0203
                case 0x0151:query=0x0251
                case 0x0152:query=0x0252
                case 0x2B10:query=0x2B11
                case 0x2B6C:query=0x2B6C
                case 0x2B2E,0x2B2F:query=model.dualQuery
                case 9 where family == .edifier:query=8
                default:throw ProtocolError.unsupported
                }
                sample = try await readRequest(query,payload:family == .huawei ? [query == 0x2B6C ? 2 : 1,0] : [])
            } else {
                do { sample = try await self.read(read) }
                catch ProtocolError.timeout where model.isW830 {
                    try await Task.sleep(for:.seconds(2))
                    guard ready, generation == token else { throw ProtocolError.disconnected }
                    sample = try await self.read(read)
                }
            }
            try Task.checkCancellation()
            guard ready,generation == token else { throw ProtocolError.disconnected }
            guard sample.observedQueries.contains(read) else { throw ProtocolError.invalidPayload }
            if matches(sample) { return .confirmed }
            try await Task.sleep(for:.milliseconds(250))
        } while Date() < until
        throw ProtocolError.readbackMismatch
    }
    func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome {
        guard canWrite(Command.setNoise,reading:Command.noise),let option=model.noiseOptions.first(where:{$0.mode == mode}) else { throw ProtocolError.unsupported }
        switch family {
        case .vivo:return try await confirmedWrite(command:0x0130,payload:option.writeBytes+model.raw["noiseSuffix"].elements.compactMap { $0.int.flatMap(UInt8.init(exactly:)) },read:Command.noise) { $0.noise == mode }
        case .huawei:
            if model.isX10Pro || model.id == "honor:earbuds-s2" {
                var bytes = option.writeBytes
                if model.isX10Pro && mode == .anc { bytes[1] = state.honorANCLevel ?? 3 }
                let token = generation
                let ack = try await request(0x2B04,payload:[1,2]+bytes)
                guard let fields = BrandFrameCodec.tlv(ack.payload), fields[127] == nil, let result = fields[2], result.count == 1 else { throw ProtocolError.invalidPayload }
                guard result[0] == 0 else { throw ProtocolError.rejected(result[0]) }
                let sample = try await read(Command.noise)
                guard ready, generation == token else { throw ProtocolError.disconnected }
                guard sample.noise == mode || (mode == .anc && sample.noise?.group == .anc),
                      !model.isX10Pro || mode.group != .anc || sample.honorANCLevel == bytes[1] else { throw ProtocolError.readbackMismatch }
                return .confirmed
            }
            return try await confirmedWrite(command:0x2B04,payload:[1,2]+option.writeBytes,read:Command.noise) { $0.noise == mode || (mode == .anc && $0.noise?.group == .anc) }
        case .edifier:
            if model.isW830 && mode == .transparency { return try await setEdifierAmbient(lastW830Ambient ?? 0) }
            return try await confirmedWrite(command:0xC1,payload:option.writeBytes,read:Command.noise) {
                self.model.isW830 && mode == .anc ? $0.edifierSlot == 1 : $0.noise == mode
            }
        default:throw ProtocolError.unsupported
        }
    }
    func setEQ(_ id:UInt8) async throws -> WriteOutcome {
        guard canWrite(Command.setEQ,reading:Command.equalizer),model.presets.contains(where:{$0.id == id}) || state.customEQ.contains(where:{$0.id == id}) else { throw ProtocolError.unsupported }
        if family == .edifier { return try await confirmedWrite(command:0xC4,payload:[id],read:Command.equalizer) { $0.eq == id } }
        return try await confirmedWrite(command:family == .vivo ? 0x0118 : 0x2B49,payload:family == .vivo ? [id] : [1,1,id],read:Command.equalizer) { $0.eq == id }
    }
    func setEdifierAmbient(_ level:Int) async throws -> WriteOutcome {
        guard canWrite(Command.setNoise,reading:Command.noise), (-3...3).contains(level),
              model.isW830 || (model.id == "edifier:W820NB" && state.edifierAmbient != nil) else { throw ProtocolError.unsupported }
        let data: [UInt8] = model.isW830 ? [27,5,UInt8(level+6)] : [3,UInt8(level+6)]
        return try await confirmedWrite(command:0xC1,payload:data,read:Command.noise) {
            $0.noise == .transparency && $0.edifierAmbient == level
        }
    }
    func setEdifierSlot(_ slot: UInt8) async throws -> WriteOutcome {
        guard model.isW830, canWrite(Command.setNoise,reading:Command.noise), (1...4).contains(slot) else { throw ProtocolError.unsupported }
        return try await confirmedWrite(command:0xC1,payload:[27,slot],read:Command.noise) { $0.edifierSlot == slot }
    }
    func setSpatial(_ value:UInt8) async throws -> WriteOutcome {
        if model.isW830, canWrite(Command.setSpatial,reading:Command.spatial), value <= 2, let extra = state.edifierSceneExtra {
            return try await confirmedWrite(command:9,payload:[value,extra],read:Command.spatial) { $0.spatial == value && $0.edifierSceneExtra == extra }
        }
        guard canWrite(Command.setSpatial,reading:Command.spatial),model.spatialModes.contains(value),family == .vivo else { throw ProtocolError.unsupported }
        return try await confirmedWrite(command:0x0139,payload:[value]+(spatialScene.map { [$0] } ?? []),read:Command.spatial) { $0.spatial == value }
    }
    func setFeature(_ feature:FeatureDefinition,enabled:Bool) async throws -> WriteOutcome {
        guard canSetFeature(feature) else { throw ProtocolError.unsupported }
        if family == .xiaomi {
            let seq=nextSequence();try await send(0xF2,payload:[3,0,47,enabled ? 1 : 0],sequence:seq)
            let token=generation
            let sample=try await read(Command.switches)
            try Task.checkCancellation()
            guard ready,generation == token else { throw ProtocolError.disconnected }
            guard sample.switches[6] == enabled else { throw ProtocolError.readbackMismatch };return .confirmed
        }
        let command:UInt16
        switch (family,feature.key) {
        case (.vivo,"wear"):command=0x0103
        case (.vivo,"game"):command=0x0151
        case (.vivo,"hearingProtection"):command=0x0152
        case (.huawei,"wear"):command=0x2B10
        case (.huawei,"game"):command=0x2B6C
        case (.huawei,"dual"):command=model.dualWrite
        case (.edifier,"game"):command=9
        default:throw ProtocolError.unsupported
        }
        return try await confirmedWrite(command:command,payload:(family == .huawei ? [1,1] : [])+[enabled ? 1 : 0],read:Command.switches) { $0.switches[feature.switchID] == enabled }
    }
    func saveEQ(_ entry:CustomEQEntry) async throws -> WriteOutcome {
        // A 36-byte readback row reserves its last 24 bytes for the UTF-8 name.
        guard family == .huawei,canWrite(Command.setCustomEQ,reading:Command.customEQ),
              entry.frequencies == model.customEQFrequencies,entry.gains.count == 10,
              entry.gains.allSatisfy({(-60...60).contains($0)}),
              FeatureCodec.validEQName(entry.name),entry.name.utf8.count <= 24 else { throw ProtocolError.unsupported }
        let id:UInt8
        if entry.id == 0 { guard let free=(UInt8(0x64)...0x66).first(where:{id in !state.customEQ.contains(where:{$0.id == id})}) else { throw ProtocolError.unsupported };id=free }
        else { guard (0x64...0x66).contains(entry.id) else { throw ProtocolError.unsupported };id=entry.id }
        let name=Array(entry.name.utf8),route=model.raw["route"].text ?? ""
        let op:UInt8=["FreeBuds6I","FreeBudsPro5","FreeArc"].contains(route) ? 1 : 0
        let payload=[1,1,id,2,1,10,5,1,op,3,10]+entry.gains.map { UInt8(bitPattern:$0) }+[4,UInt8(name.count)]+name
        return try await confirmedWrite(command:0x2B49,payload:payload,read:Command.customEQ) { $0.customEQ.contains { $0.id == id && $0.name == entry.name && $0.gains == entry.gains } }
    }
    func canOperateHost(_ operation:FeatureCodec.HostOperation,host:RemoteHost?) -> Bool {
        guard canWrite(Command.operateHost,reading:Command.hosts),operation != .automatic,let host,let latest=state.hosts.first(where:{$0.id == host.id}),!latest.current,let local=localHostAddress,latest.address != local else { return false }
        if vivoGATT {
            guard state.hosts.contains(where: { $0.address == local && $0.connection != 0 }) else { return false }
            return operation == .connect ? latest.connection == 0 : operation == .disconnect && latest.connection != 0
        }
        if operation == .connect { return !latest.connected }
        if operation == .disconnect { return latest.connected }
        return operation == .priority && family == .huawei && latest.connected
    }
    func operateHost(_ operation:FeatureCodec.HostOperation,host:RemoteHost?) async throws -> WriteOutcome {
        guard canOperateHost(operation,host:host),let host else { throw ProtocolError.unsupported }
        let command:UInt16,payload:[UInt8]
        if family == .vivo {
            if vivoGATT {
                _ = try await read(Command.hosts)
                guard canOperateHost(operation,host:host) else { throw ProtocolError.unsupported }
            }
            command=0x014A
            payload=state.hosts.flatMap { row -> [UInt8] in
                let address = vivoGATT ? row.address : Array(row.address.reversed())
                let value: UInt8 = row.id == host.id ? (operation == .disconnect ? 0 : 2) : row.connection
                return address+[value]
            }
        } else if family == .huawei {
            command=operation == .priority ? 0x2B32 : 0x2B33
            payload=[operation == .priority || operation == .connect ? 1 : 2,6]+host.address
        } else { throw ProtocolError.unsupported }
        return try await confirmedWrite(command:command,payload:payload,read:Command.hosts) { sample in
            if operation == .priority { return sample.priorityAddress == host.address }
            if self.vivoGATT {
                guard let row=sample.hosts.first(where: { $0.id == host.id }) else { return false }
                return operation == .connect ? row.connection == 2 : row.connection == 0
            }
            let connected=sample.hosts.first(where:{$0.id == host.id})?.connected ?? false
            return operation == .connect ? connected : !connected
        }
    }
    func find(_ enabled:Bool) async throws -> WriteOutcome {
        guard canWrite(Command.find,reading:nil) else { throw ProtocolError.unsupported }
        try await send(0x0120,payload:[enabled ? 1 : 0]);return .sent
    }
    func setModelOverride(_ id:String?) {
        guard !learning, !model.raw["exactIdentity"].enabled, !vivoGATT else { return }
        model=Self.resolveModel(catalog:catalog,family:family,name:name,productID:state.productID,override:id)
        codec=BrandFrameCodec(family:family,gaiaVersion:UInt8(model.raw["gaiaVersion"].int ?? 4),mbb:model.isWingcloud);onChange?()
    }
    func close() {
        exactListeningReport=false
        retiredVivoQueries.removeAll()
        connected=false;freeProHandshake=false;bes=W830Codec();spatialScene=nil;lastW830Ambient=nil
        generation=UUID();ready=false;poll?.cancel();poll=nil
        pending?.exchange.cancel();pending=nil
        codec=BrandFrameCodec(family:family,gaiaVersion:UInt8(model.raw["gaiaVersion"].int ?? 4),mbb:model.isWingcloud);codec.requireGAIA4=learning;transport.onEvent=nil;transport.close();state=DeviceState();onChange?()
    }
}

extension BrandSession: LocalLink {
    var reversibleListening: Bool { learning && exactListeningReport }

    // Generic learning can only reproduce the two complete documented
    // reports below. In particular, CC with an ambient level is not the
    // single-byte C1 dialect. A mode alone cannot prove restoration.
    private func exactLocalNoise(_ frame: BrandFrame) -> Bool? {
        let p = frame.payload
        switch (family, frame.command) {
        case (.vivo, 0x8230):
            return p.count == 4 && p[0] == 0 && p[1] <= 2 && p[2] == 3 && p[3] == 1
        case (.edifier, 0xCC):
            return p.count == 1 && (1...3).contains(p[0])
        default: return nil
        }
    }

    func readStatus(initial: Bool) async throws {
        guard learning, ready else { throw ProtocolError.disconnected }
        if !initial { _ = try? await read(Command.battery) }
        if family == .vivo {
            if initial { _ = try? await read(Command.firmware) }
            _ = try? await read(Command.wear)
        }
        try Task.checkCancellation()
    }
    func sample(_ key: LocalControl) async throws -> LocalValue {
        guard learning, ready else { throw ProtocolError.disconnected }
        let snapshot: DeviceState
        switch key {
        case .listening:
            // An unfamiliar GAIA level layout can display the current mode
            // but cannot authorize writes or satisfy a restoration check.
            snapshot = try await readRequest(family == .vivo ? 0x0230 : 0xCC,
                                             payload: family == .vivo ? [0] : [],
                                             allowReadOnlyNoise: family == .vivo)
        case .game where family == .vivo: snapshot = try await readRequest(0x0251)
        case .wear where family == .vivo: snapshot = try await readRequest(0x0203)
        case .spatial where family == .vivo: snapshot = try await read(Command.spatial)
        case .equalizer where family == .vivo: snapshot = try await read(Command.equalizer)
        default: throw ProtocolError.unsupported
        }
        guard let value = key.value(in: snapshot) else { throw ProtocolError.invalidPayload }
        return value
    }
    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome {
        guard learning else { throw ProtocolError.unsupported }
        switch (key, value) {
        case (.listening, .mode(let mode)):
            guard reversibleListening else { throw ProtocolError.unsupported }
            let outcome = try await setNoise(mode)
            guard reversibleListening else { throw ProtocolError.readbackMismatch }
            return outcome
        case (.equalizer, .preset(let id)): return try await setEQ(id)
        case (.spatial, .scene(let id)): return try await setSpatial(id)
        case (_, .flag(let enabled)):
            guard let feature = key.feature else { throw ProtocolError.unsupported }
            return try await setFeature(feature, enabled: enabled)
        default: throw ProtocolError.unsupported
        }
    }
}
