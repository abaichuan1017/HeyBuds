import Foundation
import HeyBudsProtocol

@MainActor final class RequestGate {
    private var held=false
    private var waiters:[(UUID,CheckedContinuation<Void,Error>)]=[]
    func acquire() async throws {
        try Task.checkCancellation()
        if !held { held=true; return }
        let id=UUID()
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in waiters.append((id,c)) }
        }, onCancel: { Task { @MainActor in
            if let i=self.waiters.firstIndex(where:{$0.0 == id}) { self.waiters.remove(at:i).1.resume(throwing:CancellationError()) }
        } })
    }
    func release() { if waiters.isEmpty { held=false } else { waiters.removeFirst().1.resume() } }
}
public enum WriteOutcome: String, Sendable { case confirmed, sent }

@MainActor public final class DeviceSession {
    private var opoState=DeviceState()
    public private(set) var state:DeviceState { get { additionalSession?.state ?? brandSession?.state ?? opoState } set { opoState=newValue } }
    private var opoModel:DeviceModel?
    public private(set) var model:DeviceModel? { get { if let additionalSession { return additionalSession.model };return brandSession?.model ?? opoModel } set { opoModel=newValue } }
    private var opoReady=false
    public private(set) var ready:Bool { get { additionalSession?.ready ?? brandSession?.ready ?? opoReady } set { opoReady=newValue } }
    private var brandSession:BrandSession?
    private var additionalSession:(any AdditionalSession)?
    package var local: LocalSession? { additionalSession as? LocalSession }
    package convenience init(transport: EarbudTransport, catalog: ModelCatalog, service: LocalService,
                             saved: LocalProfile?, peer: String? = nil) throws {
        self.init(transport: transport, name: "", catalog: catalog)
        let backend = try LocalSession(transport: transport, catalog: catalog, service: service, saved: saved, peer: peer)
        additionalSession = backend
        backend.onChange = { [weak self] in self?.onChange?() }
        backend.onClose = { [weak self] reason in self?.onClose?(reason) }
    }
    public var onChange: (() -> Void)?
    public var onClose: ((String?) -> Void)?
    public var interactive=false {
        didSet {
            guard oldValue != interactive else { return }
            brandSession?.interactive=interactive
            additionalSession?.interactive=interactive
            if poll != nil { refreshDeadline.wake() }
        }
    }
    public var onDiagnostic: ((String) -> Void)?
    private let catalog: ModelCatalog
    private let name: String
    private let family:EarbudFamily?
    private var overrideID: String?
    public let transport: EarbudTransport
    private var codec=OPOFrameCodec()
    private let gate=RequestGate()
    private var sequence: UInt8=0
    private var generation=UUID()
    private struct Pending {
        let command:UInt16, sequence:UInt8
        let payload:[UInt8]
        let epoch:UInt64
        var answered=false
        let exchange:AsyncExchange<OPOFrame>
        var dedicatedRead = false
    }
    private var pending:Pending?
    // The radio can ask for time while a query is waiting for its reply.
    // Serialize only the writes here, keeping that exchange open.
    private let output = RequestGate()
    private var clockReply: Task<Void, Never>?
    private var clockAnswered = false
    private var opening: OPOOpening?
    private weak var posture: PostureSession?
    package var postureSettings: [UInt8] {
        guard ready, family == .oppo, additionalSession == nil, !restricted,
              identified?.id == model?.id else { return [] }
        return PostureCodec.settings(for: model, state: state)
    }
    package func openPosture() -> PostureSession? {
        guard !postureSettings.isEmpty else { return nil }
        posture?.stop()
        let reader = PostureSession(self, settings: postureSettings)
        posture = reader
        return reader
    }
    func endPostureRequest(_ owner: PostureSession) {
        guard posture === owner, let pending, pending.dedicatedRead else { return }
        // Let any in-flight Bluetooth write finish normally before releasing the gate.
        pending.exchange.receive(.failure(CancellationError()))
    }
    func stopCalibration(_ owner: PostureSession) {
        let token = generation
        Task { [weak self, owner] in
            guard let self, self.generation == token, self.posture === owner, !self.postureSettings.isEmpty else { return }
            _ = try? await self.request(PostureCodec.detection, payload: [6, 0], timeout: 1, health: owner)
        }
    }
    func requestPosture(_ owner: PostureSession, _ command: UInt16, payload: [UInt8]) async throws -> OPOFrame {
        let ids = postureSettings
        guard posture === owner, !ids.isEmpty, owner.active else { throw ProtocolError.disconnected }
        switch command {
        case Command.setSwitch:
            guard payload.count == 2, ids.contains(payload[0]), payload[1] <= 1, canWrite(Command.setSwitch)
            else { throw ProtocolError.unsupported }
        case Command.switches:
            guard payload == [UInt8(ids.count)] + ids else { throw ProtocolError.unsupported }
        case Command.wear, PostureCodec.calibration:
            guard payload.isEmpty, state.supportedCommands?.contains(command) == true else { throw ProtocolError.unsupported }
        case PostureCodec.history:
            guard payload.count == 8 else { throw ProtocolError.invalidPayload }
        case PostureCodec.detection:
            guard payload == [6, 1], state.supportedCommands?.contains(command) == true else { throw ProtocolError.unsupported }
        default: throw ProtocolError.unsupported
        }
        return try await request(command, payload: payload, timeout: command == PostureCodec.history ? 6 : 2.5, health: owner)
    }
    private var counterSequence:UInt8?
    private var counterTimeouts=Set<UInt16>()
    private var changingNoise=false
    private var changingGestures=false
    private var modelEpoch:UInt64=0
    private var standardSPP:Bool {
        transport.serviceUUID?.uppercased() == EarbudFamily.standardSPP
    }
    private var identified:DeviceModel? {
        guard let code=state.productID else { return nil }
        return catalog.model(productID:code,name:name,matching:.oppo)
    }
    private var counterModel:DeviceModel? {
        guard state.productID != nil,let match=identified,match.id == model?.id,
              OppoRevisions.deviceCounter.contains(match.id) else { return nil }
        return match
    }
    private var restricted:Bool {
        if identified == nil, catalog.model(productID:nil,name:name,matching:.oppo)?.isOppoRevision == true {
            return true
        }
        if let code=state.productID {
            if OppoRevisions.shared[code] != nil && identified == nil { return true }
            if OppoRevisions.readOnly.contains(code) { return true }
        }
        if let hardware=identified {
            if OppoRevisions.readOnly.contains(hardware.id) { return true }
            if (hardware.isOppoRevision || hardware.id == "067452"),hardware.id != model?.id { return true }
        }
        if let model,model.isOppoRevision || model.isT500 {
            return identified?.id != model.id || OppoRevisions.readOnly.contains(model.id)
        }
        return false
    }
    private var noiseReportRevision:UInt64=0
    private let refreshDeadline = RefreshDeadline()
    private var poll:Task<Void,Never>?
    private var last:[UInt16:Date]=[:]
    private var retrySwitchAfter:[UInt8:Date]=[:]

    public init(transport:EarbudTransport, name:String, catalog:ModelCatalog, overrideID:String?=nil, family:EarbudFamily?=nil, localHostAddress:[UInt8]?=nil, advertisedModelID:String?=nil) {
        self.transport=transport; self.name=name; self.catalog=catalog
        let selectedFamily=family ?? catalog.family(name:name)
        self.family=selectedFamily
        self.overrideID=catalog.validOverride(overrideID,family:selectedFamily)
        guard let selectedFamily else { return }
        switch selectedFamily {
        case .oppo:
            opoModel=catalog.model(productID:nil,name:name,override:self.overrideID,matching:.oppo)
        case .sony:
            let sony=SonySession(transport:transport,name:name,catalog:catalog,serviceUUID:transport.serviceUUID,advertisedModelID:advertisedModelID)
            sony.onDiagnostic={ [weak self] line in self?.onDiagnostic?(line) }
            additionalSession=sony
        case .samsung:additionalSession=SamsungSession(transport:transport,name:name,catalog:catalog)
        case .google:additionalSession=GoogleSession(transport:transport,name:name,catalog:catalog)
        case .bose:additionalSession=BoseSession(transport:transport,name:name,catalog:catalog)
        case .nothing:additionalSession=NothingSession(transport:transport,name:name,catalog:catalog)
        case .soundcore:additionalSession=SoundcoreSession(transport:transport,name:name,catalog:catalog)
        case .sennheiser:additionalSession=SennheiserSession(transport:transport,name:name,catalog:catalog)
        case .rose: additionalSession = RoseSession(transport: transport, name: name, catalog: catalog)
        case .qcy: additionalSession = QCYSession(transport: transport, name: name, catalog: catalog)
        case .baseus: additionalSession = BaseusSession(transport: transport, name: name, catalog: catalog)
        case .earfun: additionalSession = EarFunSession(transport: transport, name: name, catalog: catalog)
        case .bowersWilkins:additionalSession=Px8S2Session(transport:transport,name:name,catalog:catalog)
        case .jbl:additionalSession=JBLSession(transport:transport,name:name,catalog:catalog)
        case .xiaomi:
            if let profile=XiaomiProfile.named(name) {
                additionalSession=profile.systemBatteryOnly || (profile.hasSystemBattery && transport is any SystemBatterySource)
                    ? XiaomiBatterySession(transport:transport,name:name,catalog:catalog)
                    : XiaomiSession(transport:transport,name:name,catalog:catalog)
                (additionalSession as? XiaomiSession)?.onDiagnostic={ [weak self] line in self?.onDiagnostic?(line) }
                break
            }
            fallthrough
        case .huawei,.vivo,.edifier:
            let backend=BrandSession(transport:transport,name:name,catalog:catalog,family:selectedFamily,overrideID:self.overrideID,localHostAddress:localHostAddress)
            brandSession=backend
            backend.onChange={ [weak self] in self?.onChange?() }
            backend.onClose={ [weak self] reason in self?.onClose?(reason) }
            backend.onDiagnostic={ [weak self] line in self?.onDiagnostic?(line) }
        }
        additionalSession?.onChange={ [weak self] in self?.onChange?() }
        additionalSession?.onClose={ [weak self] reason in self?.onClose?(reason) }
    }
    public func open() async throws {
        if let additionalSession { try await additionalSession.open();return }
        guard family != nil else { throw ProtocolError.unsupported }
        if let brandSession { try await brandSession.open();return }
        guard family == .oppo else { throw ProtocolError.unsupported }
        let token=generation
        transport.onEvent = { [weak self] event in
            guard let self, self.generation == token else { return }
            switch event {
            case .data(let bytes): self.receive(bytes)
            case .closed(let reason): self.close(); self.onClose?(reason)
            }
        }
        let named=catalog.model(productID:nil,name:name,matching:.oppo)
        if standardSPP && named?.id != "8CD10F" { throw ProtocolError.unsupported }
        try await transport.open()
        guard generation == token else { throw ProtocolError.disconnected }
        if transport.label == "BLE GATT" {
            let handshake = OPOOpening()
            opening = handshake
            defer { if opening === handshake { opening = nil } }
            sequence = 2
            let bitmap = try await handshake.start(on: transport)
            guard generation == token else { throw ProtocolError.disconnected }
            if let bitmap { state.apply(bitmap) }
            clockAnswered = true
        }
        codec.modelID=named?.id
        codec.acceptsRealmeHeader=named.map { OppoRevisions.alternateHeader.contains($0.id) } == true
        // Look up the device before admitting any non-echo exchanges.
        let productFirst=named.map { OppoRevisions.deviceCounter.contains($0.id) } == true
        if productFirst { _ = try? await request(Command.product) }
        if standardSPP && (identified?.id != "8CD10F" || restricted) { throw ProtocolError.unsupported }
        if state.supportedCommands == nil { _ = try? await request(Command.capabilities) }
        if !productFirst { _ = try? await request(Command.product) }
        try Task.checkCancellation()
        guard generation == token else { throw ProtocolError.disconnected }
        _ = try? await request(Command.battery)
        if standardSPP && state.batteries.isEmpty {
            _ = try? await request(Command.noise,payload:[1,1])
            guard state.observedQueries.contains(Command.noise) else { throw ProtocolError.invalidPayload }
        }
        guard !state.observedQueries.isEmpty || !state.batteries.isEmpty else { throw TransportFailure.unavailable("Control channel opened but no OPOv1 response arrived") }
        ready=true; onChange?()
    }
    public func initialize() async {
        if let additionalSession { await additionalSession.initialize();return }
        if let brandSession { await brandSession.initialize();return }
        let token=generation
        if !restricted { await subscribe() }
        for (command,payload) in initialQueries() {
            guard generation == token, ready, !Task.isCancelled else { return }
            _ = try? await request(command,payload:payload)
            if transport.label == "BLE GATT" { try? await Task.sleep(for:.milliseconds(200)) }
        }
        guard generation == token, ready else { return }
        startPolling()
    }
    public func setModelOverride(_ id:String?) {
        if additionalSession != nil { return }
        guard id == nil || catalog.validOverride(id,family:family) != nil else { return }
        if let brandSession { brandSession.setModelOverride(id);return }
        guard family == .oppo else { return }
        posture?.stop()
        overrideID=id
        let next=catalog.model(productID:state.productID,name:name,override:id,matching:.oppo)
        if next?.id != model?.id {
            modelEpoch &+= 1
            let old=state
            state=DeviceState()
            state.batteries=old.batteries
            state.productID=old.productID
            state.supportedCommands=old.supportedCommands
            last.removeAll()
            retrySwitchAfter.removeAll()
            model=next
            refreshDeadline.wake()
        }
        onChange?()
    }
    public var supportsSpatialAudio: Bool {
        if let local { return local.canWrite(Command.setSpatial, reading: Command.spatial) }
        if let xiaomi=additionalSession as? XiaomiSession { return xiaomi.canWrite(Command.setSpatial) }
        if additionalSession != nil { return false }
        if let brandSession { return brandSession.supportsSpatialAudio }
        guard model?.spatialModes.isEmpty == false else { return false }
        if let commands=state.supportedCommands { return commands.isSuperset(of:[Command.spatial,Command.setSpatial]) }
        return state.spatial != nil
    }
    public var availableFeatures:[FeatureDefinition] {
        if let additionalSession { return additionalSession.availableFeatures }
        if let brandSession { return brandSession.availableFeatures }
        guard let model else { return [] }
        var features=model.features
        if !model.spatialModes.isEmpty, !supportsSpatialAudio,
           (state.supportedCommands?.contains(Command.setSwitch) == true || state.switches[0x1B] != nil),
           !features.contains(where:{$0.key == "spatialSound"}) { features.append(FeatureDefinition("spatialSound",0x1B)) }
        return features
    }
    public func canQuery(_ command:UInt16) -> Bool {
        if let additionalSession { return additionalSession.canQuery(command) }
        if let brandSession { return brandSession.canQuery(command) }
        if counterTimeouts.contains(command) { return false }
        if [Command.product,Command.capabilities,Command.battery].contains(command) { return true }
        if restricted {
            if command == Command.firmware { return true }
            if command == Command.noise && model?.realmeNoise == true { return true }
            // Some firmware never answers 0103. Keep passive bitmap reads,
            // without authorizing model-specific writes from a name.
            if state.productID == nil, state.supportedCommands?.contains(command) == true {
                return [Command.wear,Command.codec,Command.customEQ,Command.equalizer].contains(command)
            }
            return false
        }
        if command == Command.switches { return true }
        if let model, model.isOppoRevision {
            if command == Command.gestures && OppoRevisions.gestures.contains(model.id) {
                return state.supportedCommands?.contains(command) ?? true
            }
            if model.usesScopedOppoControls {
                if let commands=state.supportedCommands,!commands.contains(command) { return false }
                switch command {
                case Command.noise: return !model.noiseOptions.isEmpty
                case Command.equalizer: return !model.presets.isEmpty
                case Command.wear: return state.supportedCommands?.contains(command) ?? model.function["wearDetection"].enabled
                case Command.codec,Command.customEQ:
                    return counterModel == nil && state.supportedCommands?.contains(command) == true
                case Command.firmware: return true
                default: return false
                }
            }
        }
        if let supported=state.supportedCommands { return supported.contains(command) }
        guard let model else { return false }
        switch command {
        case Command.noise: return !model.noiseOptions.isEmpty
        case Command.equalizer: return !model.presets.isEmpty
        case Command.spatial: return !model.spatialModes.isEmpty
        case Command.customEQ: return !model.customEQFrequencies.isEmpty
        case Command.bass: return model.function["bassEngineSupport"].enabled
        case Command.gameSound: return !model.gameTypes.isEmpty
        case Command.hosts: return model.hostOperationAvailable("displayPairedDevice",firmware:state.firmwareRevision)
        case Command.priority: return model.hostOperationAvailable("setPriorityDevice",firmware:state.firmwareRevision)
        case Command.wear: return model.function["wearDetection"].enabled
        case Command.gestures: return !model.function["control"].elements.isEmpty
        case Command.firmware,Command.codec: return true
        default: return false
        }
    }
    public func canWrite(_ command:UInt16, reading:UInt16?=nil) -> Bool {
        if let additionalSession { return additionalSession.canWrite(command,reading:reading) }
        if let brandSession { return brandSession.canWrite(command,reading:reading) }
        guard ready, let model, !restricted, !counterTimeouts.contains(command),
              !counterTimeouts.contains(reading ?? command) else { return false }
        if model.isT500, command == Command.setNoise { return state.noise != nil }
        if model.isOppoRevision {
            guard identified?.id == model.id else { return false }
            if model.usesScopedOppoControls {
                switch command {
                case Command.setEQ: guard !model.presets.isEmpty else { return false }
                case Command.setNoise: guard !model.noiseOptions.isEmpty else { return false }
                case Command.setSwitch: guard model.supportsGame || !model.features.isEmpty else { return false }
                case Command.setGestures: guard OppoRevisions.gestures.contains(model.id) else { return false }
                case Command.find: guard model.function["findDevice"].enabled else { return false }
                default: return false
                }
            }
            if OppoRevisions.deviceCounter.contains(model.id),counterModel == nil { return false }
            if ["067814","06E410"].contains(model.id),state.productID != model.id { return false }
            if model.function["dualToggleOnly"].enabled && command == Command.operateHost { return false }
            if command == Command.setNoise && model.noiseOptions.isEmpty { return false }
        }
        if let supported=state.supportedCommands {
            return supported.contains(command) && (reading.map { supported.contains($0) && state.observedQueries.contains($0) } ?? true)
        }
        return reading.map { state.observedQueries.contains($0) } ?? false
    }
    public func refresh() async {
        if let additionalSession { await additionalSession.refresh();return }
        if let brandSession { await brandSession.refresh();return }
        guard ready, !Task.isCancelled else { return }
        // Re-read all three battery slots immediately, even if a recent partial
        // notification has postponed polling (for example when opening the case).
        _ = try? await request(Command.battery)
        for (c,p) in initialQueries() where !Task.isCancelled && ready { _ = try? await request(c,payload:p) }
    }
    private var switchRequests:[[UInt8]] {
        guard let model, model.isOppoRevision, model.id != "06EC10" else { return [FeatureCodec.switchQuery(model:model)] }
        // Unsupported ids can poison a batch. Request one known setting at a time.
        var ids=model.features.map(\.switchID)
        if model.supportsGame { ids.append(state.supportedCommands?.contains(Command.setGameSound) == true ? 0x28 : 6) }
        if !model.spatialModes.isEmpty { ids.append(0x1B) }
        if model.function["spatialHiResMutex"].enabled { ids.append(0x18) }
        return Set(ids).sorted().map { [1,$0] }
    }
    private var gestureRequest:[UInt8] {
        model.map { OppoRevisions.gestures.contains($0.id) } == true ? [] : [2,3,1]
    }
    private func initialQueries() -> [(UInt16,[UInt8])] {
        let switches:[(UInt16,[UInt8])]=switchRequests.map { (Command.switches,$0) }
        let queries:[(UInt16,[UInt8])]=[(Command.noise,[1,1])] + switches + [
            (Command.equalizer,[]),(Command.spatial,[]),(Command.firmware,[]),(Command.codec,[]),(Command.wear,[]),
            (Command.customEQ,[]),(Command.bass,[]),(Command.gameSound,[]),(Command.hosts,[]),(Command.priority,[]),
            (Command.gestures,gestureRequest)]
        return queries.filter { canQuery($0.0) && !(model?.isT500 == true && $0.0 == Command.noise) }
    }
    private func subscribe() async {
        if ["062012","063412"].contains(identified?.id ?? "") { return }
        guard let frame=try? await request(0x0200), frame.payload.count >= 2, frame.payload[0] == 0 else { return }
        let p=frame.payload
        guard p.count == 2+Int(p[1]) else { return }
        // Only event types with documented semantics; unknown notification subscriptions are unnecessary.
        let events=Array(p.dropFirst(2).prefix(Int(p[1]))).filter { [UInt8(1),2,3,5,6,0x11,0xF2].contains($0) }
        guard !events.isEmpty else { return }
        if state.supportedCommands?.contains(0x0205) == true {
            // Wear + battery only: firmware does not ACK. Avoid three timeouts.
            if p != [0,2,2,1] { _ = try? await request(0x0205,payload:[UInt8(events.count)]+events) }
            return
        }
        for event in events where !Task.isCancelled { _ = try? await request(0x0201,payload:[event]) }
    }
    private var periodicReads: [(UInt16, [UInt8], TimeInterval)] {
        let intervals: [(UInt16, [UInt8], TimeInterval)] = [
            (Command.battery, [], interactive ? 10 : 40), (Command.noise, [1,1], interactive ? 5 : 40),
            (Command.switches, [], interactive ? 12 : 60), (Command.equalizer, [], interactive ? 20 : 90),
            (Command.spatial, [], interactive ? 20 : 90), (Command.hosts, [], interactive ? 30 : 120),
            (Command.priority, [], interactive ? 30 : 120)
        ]
        return intervals.filter { canQuery($0.0) && !(model?.isT500 == true && $0.0 == Command.noise) }
    }
    private var nextRefresh: TimeInterval {
        let queries = periodicReads.map { (last[$0.0] ?? .distantPast, $0.2) }
        return RefreshDeadline.delay(queries: queries, batteries: state.batteries)
    }
    private func startPolling() {
        poll?.cancel()
        let token = generation
        poll=Task { [weak self, refreshDeadline] in
            while !Task.isCancelled, let delay = self?.nextRefresh {
                do { try await refreshDeadline.wait(delay) } catch { return }
                guard let self, self.ready, self.generation == token else { return }
                let epoch = self.modelEpoch
                for (command,payload,interval) in self.periodicReads {
                    guard !Task.isCancelled, self.ready, self.generation == token else { return }
                    if epoch != self.modelEpoch { break }
                    if Date().timeIntervalSince(self.last[command] ?? .distantPast) >= interval {
                        for request in command == Command.switches ? self.switchRequests : [payload] {
                            guard self.ready, !Task.isCancelled, self.generation == token else { return }
                            if epoch != self.modelEpoch { break }
                            if command == Command.switches, self.model?.isOppoRevision == true,
                               request.count == 2,request.first == 1 {
                                let id=request[1]
                                if let retry=self.retrySwitchAfter[id],retry > Date() { continue }
                                let epoch=self.modelEpoch
                                let reply=try? await self.request(command,payload:request)
                                if self.ready,epoch == self.modelEpoch {
                                    self.retrySwitchAfter[id]=reply == nil ? Date().addingTimeInterval(60) : nil
                                }
                            } else {
                                _ = try? await self.request(command,payload:request)
                            }
                        }
                        guard self.ready, self.generation == token, !Task.isCancelled else { return }
                        if self.modelEpoch == epoch { self.last[command] = Date() }
                    }
                }
                let cutoff=Date().addingTimeInterval(-120)
                let stale=self.state.batteries.filter { $0.value.updatedAt < cutoff }.map(\.key)
                for slot in stale { self.state.batteries.removeValue(forKey:slot) }
                if !stale.isEmpty { self.onChange?() }
            }
        }
    }
    /// Safe documented query surface for the diagnostic probe. No arbitrary raw writes.
    public func query(_ command:UInt16, payload:[UInt8]=[], timeout:Double=2.5) async throws -> OPOFrame {
        guard family == .oppo else { throw ProtocolError.unsupported }
        guard Command.safeQueries.contains(command) else { throw ProtocolError.unsupported }
        return try await request(command,payload:payload,timeout:timeout)
    }
    private func request(_ command:UInt16, payload:[UInt8]=[], timeout:Double=2.5,reading:UInt16?=nil,health:PostureSession?=nil,beforeSend:(() -> Void)?=nil) async throws -> OPOFrame {
        guard family == .oppo else { throw ProtocolError.unsupported }
        let token=generation, expectedModel=model?.id, epoch=modelEpoch
        try await gate.acquire(); defer { gate.release() }
        try Task.checkCancellation()
        guard generation == token, modelEpoch == epoch else { throw ProtocolError.disconnected }
        if Command.allowedWrites.contains(command) {
            guard !restricted, model?.id == expectedModel,
                  !counterTimeouts.contains(reading ?? command) else { throw ProtocolError.unsupported }
        }
        sequence = sequence == 0x7F ? 1 : sequence + 1
        let seq=sequence, exchange=AsyncExchange<OPOFrame>()
        let bytes=try OPOFrameCodec.encode(OPOFrame(command:command,sequence:seq,payload:payload))
        if counterTimeouts.contains(command) { throw ProtocolError.unsupported }
        let usesCounter=counterModel != nil
        let next=Pending(command:command | 0x8000,sequence:seq,payload:payload,epoch:epoch,exchange:exchange,dedicatedRead:health != nil)
        defer { if pending?.exchange === exchange { pending=nil } }
        do { return try await exchange.run(timeout:timeout,timeoutError:ProtocolError.timeout(command),abortSend:{ [weak self] in
            self?.close(); self?.onClose?("Bluetooth write did not complete")
        },send:{ [weak self,transport] in
            guard let self, self.generation == token else { throw ProtocolError.disconnected }
            try await self.output.acquire()
            defer { self.output.release() }
            try await transport.sendRequest(bytes) {
                guard self.generation == token, self.modelEpoch == epoch else { throw ProtocolError.disconnected }
                if Command.allowedWrites.contains(command), self.model?.id != expectedModel || self.restricted {
                    throw ProtocolError.unsupported
                }
                if let health {
                    guard self.posture === health, self.model?.id == expectedModel,
                          !self.postureSettings.isEmpty,
                          health.active || (command == PostureCodec.detection && payload == [6, 0])
                    else { throw ProtocolError.disconnected }
                    health.didBegin(command, payload: payload)
                }
                self.pending = next
                beforeSend?()
            }
        }) } catch {
            // An unanswered counter request cannot be distinguished from its
            // delayed reply on retry. Quarantine that command until reconnect.
            if generation == token, usesCounter, pending?.exchange === exchange, pending?.answered == false {
                counterTimeouts.insert(command)
                onChange?()
            }
            throw error
        }
    }
    private func accepts(_ frame:OPOFrame, pending:Pending) -> Bool {
        let echo=frame.sequence == pending.sequence
        if frame.command == 0x8103 {
            var sample=DeviceState()
            sample.apply(frame)
            if let pinned=state.productID, let next=sample.productID, next != pinned { return false }
            if echo { return true }
            guard let code=sample.productID, let hardware=catalog.model(productID:code,name:name,matching:.oppo),
                  hardware.id == catalog.model(productID:nil,name:name,matching:.oppo)?.id,
                  OppoRevisions.deviceCounter.contains(hardware.id),state.productID == nil else { return false }
            counterSequence=frame.sequence
            return true
        }
        if frame.command == 0x810D,model?.isOppoRevision == true,pending.payload.count == 2,
           pending.payload.first == 1,frame.payload.first == 0 {
            guard frame.payload.count == 4,frame.payload[1] == 1,
                  frame.payload[2] == pending.payload[1],frame.payload[3] <= 1 else { return false }
        }
        guard let hardware=counterModel else { return echo }
        guard OppoRevisions.validReply(frame,request:pending.payload,model:hardware) else { return false }
        if let previous=counterSequence {
            let advance=frame.sequence &- previous
            guard advance > 0 && advance < 128 else { return false }
        }
        counterSequence=frame.sequence
        return true
    }
    private func answerTimeRequest(_ frame: OPOFrame) {
        // QuickBuds §11: Nord Buds 3 Pro may reset the Classic link if its
        // request is unanswered. Do not infer protocol from generic SPP.
        guard !clockAnswered, transport.label != "BLE GATT", let uuid = transport.serviceUUID?.uppercased(),
              EarbudFamily.oppo.classicServiceUUIDs.contains(uuid),
              let hardware = state.productID == nil ? catalog.model(productID:nil, name:name, matching:.oppo) : identified,
              ["064414", "065414"].contains(hardware.id), OPOOpening.isTimeRequest(frame)
        else { return }
        clockAnswered = true
        let token = generation
        clockReply = Task { [weak self] in
            guard let self else { return }
            do { try await self.output.acquire() } catch { return }
            defer { self.output.release() }
            guard token == self.generation, !Task.isCancelled,
                  let current = self.state.productID == nil ? self.catalog.model(productID:nil, name:self.name, matching:.oppo) : self.identified,
                  current.id == hardware.id else { return }
            try? await self.transport.send(OPOOpening.reply(sequence: frame.sequence))
        }
    }

    private func receive(_ bytes:Data) {
        for frame in codec.feed(bytes) {
            if frame.command == PostureCodec.event {
                guard let posture, posture.active else { continue }
                // History can arrive without a separate 0x8126 acknowledgment.
                if frame.payload.first == 3, let p = pending, p.dedicatedRead,
                   !p.answered, p.command == (PostureCodec.history | 0x8000) {
                    pending?.answered = true
                    p.exchange.receive(.success(frame))
                }
                posture.receive(frame.payload)
                continue
            }
            if pending?.dedicatedRead != true && ![0x8126, 0x8129, 0x840D].contains(frame.command) {
                onDiagnostic?(String(format:"RX %04X, %d bytes",frame.command,frame.payload.count))
            }
            if let opening, opening.consume(frame) { continue }
            if frame.command == 0x0500 { answerTimeRequest(frame); continue }
            if frame.command == 0x8202, frame.payload.count >= 2, frame.payload[0] == 0 {
                let body=Array(frame.payload.dropFirst())
                state.apply(OPOFrame(command:0x0204,payload:body),t500:model?.isT500 == true,model:model)
                noteNotification(body)
                onChange?(); continue
            }
            // Response identity includes the sequence. Push notifications have no pending request.
            if frame.command & 0x8000 != 0 {
                guard let p=pending, !p.answered, frame.command == p.command,
                      p.epoch == modelEpoch || frame.command == 0x8103,
                      accepts(frame,pending:p) else { continue }
                pending?.answered=true
                let directPriority=frame.command == Command.priority | 0x8000 && FeatureCodec.hostPriority(frame.payload) != nil
                let subscription=frame.command == 0x8205 && OppoRevisions.subscriptionAck(frame.payload,request:p.payload)
                if let status=frame.payload.first, status != 0, !directPriority, !subscription {
                    p.exchange.receive(.failure(ProtocolError.rejected(status))); continue
                }
                // A health-only switch reply must never replace unrelated settings.
                if p.dedicatedRead { p.exchange.receive(.success(frame)); continue }
                state.apply(frame,t500:model?.isT500 == true,model:model)
                if frame.command == 0x8103 {
                    model=catalog.model(productID:state.productID,name:name,override:overrideID,matching:.oppo)
                    if counterModel != nil,counterSequence == nil {
                        counterSequence=frame.sequence
                    }
                    codec.modelID=identified?.id
                    codec.acceptsRealmeHeader=identified.map { OppoRevisions.alternateHeader.contains($0.id) } == true
                }
                last[frame.command & ~0x8000]=Date()
                p.exchange.receive(.success(frame))
            } else {
                state.apply(frame,t500:model?.isT500 == true,model:model)
                if frame.command == 0x0204 { noteNotification(frame.payload) }
            }
            onChange?()
        }
    }
    private func noteNotification(_ payload:[UInt8]) {
        guard let event=payload.first else { return }
        if let command=[UInt8(1):Command.battery,2:Command.wear,3:Command.noise][event] { last[command]=Date() }
        if event == 3 {
            var sample=DeviceState()
            sample.applyNoise(Array(payload.dropFirst()),t500:model?.isT500 == true,model:model)
            if sample.noise != nil { noiseReportRevision &+= 1 }
        }
        if event == 5 { last[Command.switches] = .distantPast; refreshDeadline.wake() }
        if event == 6 || event == 0xF2 {
            last[Command.hosts] = .distantPast
            last[Command.priority] = .distantPast
            refreshDeadline.wake()
        }
    }
    public func close() {
        if let additionalSession { additionalSession.close();return }
        if let brandSession { brandSession.close();return }
        ready=false; generation=UUID(); poll?.cancel(); poll=nil
        opening?.cancel(); opening = nil
        clockReply?.cancel(); clockReply = nil; clockAnswered = false
        posture?.stop(); posture=nil
        pending?.exchange.cancel(); pending=nil
        counterTimeouts.removeAll(); counterSequence=nil
        retrySwitchAfter.removeAll()
        transport.onEvent=nil; transport.close(); codec.reset(); state=DeviceState(); last.removeAll(); onChange?()
    }
    @discardableResult private func write(_ command:UInt16, payload:[UInt8], read:UInt16?, readPayload:[UInt8]=[], matches:(DeviceState) -> Bool) async throws -> WriteOutcome {
        guard canWrite(command,reading:read) else { throw ProtocolError.unsupported }
        let token=generation, epoch=modelEpoch
        _ = try await request(command,payload:payload,timeout:3,reading:read)
        try Task.checkCancellation()
        guard ready, generation == token, modelEpoch == epoch else { throw ProtocolError.disconnected }
        guard let read else { return .sent }
        let delayed=command == Command.setSwitch && payload.first.map { [6,0x28].contains($0) } == true && model?.isOppoRevision == true
        let deadline=ContinuousClock.now.advanced(by:.seconds(2))
        repeat {
            let frame=try await request(read,payload:readPayload)
            try Task.checkCancellation()
            guard ready, generation == token, modelEpoch == epoch else { throw ProtocolError.disconnected }
            var sample=DeviceState()
            sample.apply(frame,t500:model?.isT500 == true,model:model)
            guard sample.observedQueries.contains(read) else { throw ProtocolError.invalidPayload }
            if matches(sample) { return .confirmed }
            guard delayed else { break }
            try await Task.sleep(for:.milliseconds(250))
            guard ready, generation == token, modelEpoch == epoch else { throw ProtocolError.disconnected }
        } while ContinuousClock.now < deadline
        throw ProtocolError.readbackMismatch
    }
    public func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.setNoise(mode) }
        if let brandSession { return try await brandSession.setNoise(mode) }
        guard let option=model?.noiseOptions.first(where:{$0.mode == mode}) else { throw ProtocolError.unsupported }
        // Buds Z2 can return its old mode before the new report arrives.
        if model?.realmeNoise == true || model?.id == "061014" {
            guard !changingNoise,canWrite(Command.setNoise,reading:Command.noise) else { throw ProtocolError.unsupported }
            changingNoise=true
            defer { changingNoise=false }
            let token=generation, id=model?.id, epoch=modelEpoch
            var revision=noiseReportRevision
            do {
                _ = try await request(Command.setNoise,payload:option.payload,timeout:1,reading:Command.noise,
                                      beforeSend:{ revision=self.noiseReportRevision })
            } catch ProtocolError.timeout(_) {
                // T200x sometimes sends a push before ACK and increments the
                // latter's sequence. Never relax echo matching for that model.
                guard id == "065852" else { throw ProtocolError.timeout(Command.setNoise) }
            }
            let deadline=ContinuousClock.now.advanced(by:.seconds(id == "064C12" ? 9 : 3))
            repeat {
                try Task.checkCancellation()
                guard ready,generation == token, modelEpoch == epoch,model?.id == id else { throw ProtocolError.disconnected }
                if noiseReportRevision != revision && state.noise == mode { return .confirmed }
                do {
                    let frame=try await request(Command.noise,payload:[1,1],timeout:1)
                    guard ready,generation == token, modelEpoch == epoch,model?.id == id else { throw ProtocolError.disconnected }
                    var sample=DeviceState()
                    sample.apply(frame,model:model)
                    if sample.noise == mode { return .confirmed }
                } catch ProtocolError.timeout(_) where counterModel == nil { }
                if noiseReportRevision != revision && state.noise == mode { return .confirmed }
                try await Task.sleep(for:.milliseconds(400))
            } while ContinuousClock.now < deadline
            throw ProtocolError.readbackMismatch
        }
        if model?.isT500 == true {
            guard canWrite(Command.setNoise) else { throw ProtocolError.unsupported }
            var reportRevision=noiseReportRevision
            let token=generation, epoch=modelEpoch
            // Some T500 firmware only pushes state and does not ACK the write.
            do { _ = try await request(Command.setNoise,payload:option.payload,timeout:1,beforeSend:{ reportRevision=self.noiseReportRevision }) }
            catch ProtocolError.timeout(_) { }
            let deadline=Date().addingTimeInterval(2)
            while Date() < deadline {
                try Task.checkCancellation()
                guard ready, generation == token, modelEpoch == epoch else { throw ProtocolError.disconnected }
                if noiseReportRevision != reportRevision, state.noise == mode { return .confirmed }
                try await Task.sleep(for:.milliseconds(50))
            }
            throw ProtocolError.readbackMismatch
        }
        return try await write(Command.setNoise,payload:option.payload,read:Command.noise,readPayload:[1,1]) { $0.noise == mode }
    }
    public func setEQ(_ id:UInt8) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.setEQ(id) }
        if let brandSession { return try await brandSession.setEQ(id) }
        guard model?.presets.contains(where:{$0.id == id && $0.available(firmware:state.firmwareRevision)}) == true || state.customEQ.contains(where:{$0.id == id}) else { throw ProtocolError.unsupported }
        if model?.gameBlocksEQ == true, (state.gameSound ?? 0) > 0 { _ = try await setGameSound(0) }
        return try await write(Command.setEQ,payload:[id],read:Command.equalizer) { $0.eq == id }
    }
    public func setSonyAmbient(level:Int,focusOnVoice:Bool) async throws -> WriteOutcome {
        guard let sonySession=additionalSession as? SonySession else { throw ProtocolError.unsupported }
        return try await sonySession.setAmbient(level:level,focusOnVoice:focusOnVoice)
    }
    public func setSonyFocusOnVoice(_ enabled:Bool) async throws -> WriteOutcome {
        guard let sonySession=additionalSession as? SonySession else { throw ProtocolError.unsupported }
        return try await sonySession.setFocusOnVoice(enabled)
    }
    public var boseCNC:BoseCNCState? { (additionalSession as? BoseSession)?.cnc }
    public var canSetBoseCNC:Bool { (additionalSession as? BoseSession)?.canSetCNC == true }
    public func setBoseCNC(_ level:UInt8) async throws -> WriteOutcome {
        guard let bose=additionalSession as? BoseSession else { throw ProtocolError.unsupported }
        return try await bose.setCNC(level)
    }
    public func setSamsungTouchLocked(_ locked:Bool) async throws -> WriteOutcome {
        guard let samsung=additionalSession as? SamsungSession else { throw ProtocolError.unsupported }
        return try await samsung.setTouchLocked(locked)
    }
    public func setPromptVolume(_ value: UInt8) async throws -> WriteOutcome {
        guard let qcy = additionalSession as? QCYSession else { throw ProtocolError.unsupported }
        return try await qcy.setPrompt(value)
    }
    public func setSamsungAmbientLevel(_ level:Int) async throws -> WriteOutcome {
        guard let samsung=additionalSession as? SamsungSession else { throw ProtocolError.unsupported }
        return try await samsung.setAmbientLevel(level)
    }
    public func setSamsungANCLevel(_ level:Int) async throws -> WriteOutcome {
        guard let samsung=additionalSession as? SamsungSession else { throw ProtocolError.unsupported }
        return try await samsung.setANCLevel(level)
    }
    public func setEdifierAmbient(_ level:Int) async throws -> WriteOutcome {
        guard let brandSession else { throw ProtocolError.unsupported }
        return try await brandSession.setEdifierAmbient(level)
    }
    public func setEdifierSlot(_ slot:UInt8) async throws -> WriteOutcome {
        guard let brandSession else { throw ProtocolError.unsupported }
        return try await brandSession.setEdifierSlot(slot)
    }
    public func setSpatial(_ mode:UInt8) async throws -> WriteOutcome {
        if let local { return try await local.setSpatial(mode) }
        if let xiaomi=additionalSession as? XiaomiSession { return try await xiaomi.setSpatial(mode) }
        if let brandSession { return try await brandSession.setSpatial(mode) }
        guard model?.spatialModes.contains(mode) == true else { throw ProtocolError.unsupported }
        if mode > 0, model?.function["spatialHiResMutex"].enabled == true {
            guard state.switches[0x18] == false else { throw ProtocolError.unsupported }
        }
        if mode > 0, model?.gameBlocksSpatial == true, (state.gameSound ?? 0) > 0 { _ = try await setGameSound(0) }
        return try await write(Command.setSpatial,payload:[mode],read:Command.spatial) { $0.spatial == mode }
    }
    public func setFeature(_ feature:FeatureDefinition, enabled:Bool) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.setFeature(feature,enabled:enabled) }
        if let brandSession { return try await brandSession.setFeature(feature,enabled:enabled) }
        guard canSetFeature(feature) else { throw ProtocolError.unsupported }
        if feature.key == "spatialSound", enabled, model?.gameBlocksSpatial == true, (state.gameSound ?? 0) > 0 { _ = try await setGameSound(0) }
        return try await write(Command.setSwitch,payload:[feature.switchID,enabled ? 1 : 0],read:Command.switches,
            readPayload:model?.isOppoRevision == true && model?.id != "06EC10" ? [1,feature.switchID] : FeatureCodec.switchQuery(model:model)) { $0.switches[feature.switchID] == enabled }
    }
    public func canSetFeature(_ feature:FeatureDefinition) -> Bool {
        if let local {
            return local.availableFeatures.contains(feature) && local.canWrite(Command.setSwitch, reading: Command.switches)
        }
        if let brandSession { return brandSession.canSetFeature(feature) }
        guard availableFeatures.contains(feature) || gameFeature == feature,
              state.switches[feature.switchID] != nil,
              canWrite(Command.setSwitch,reading:Command.switches) else { return false }
        return feature.key != "hearing" || (state.supportedCommands?.isSuperset(of:[0x0115,0x040D]) ?? false)
    }
    public var gameFeature: FeatureDefinition? {
        if let local { return local.availableFeatures.first { $0.key == "game" } }
        if let brandSession { return brandSession.gameFeature }
        guard model?.supportsGame == true else { return nil }
        if model?.isOppoRevision == true && model?.id != "06EC10" {
            let key:UInt8=state.supportedCommands?.contains(Command.setGameSound) == true ? 0x28 : 6
            return state.switches[key] == nil ? nil : FeatureDefinition("game",key)
        }
        let modern=state.switches[0x28] != nil, legacy=state.switches[6] != nil
        return modern && (model?.gameTypes.isEmpty == false || !legacy) ? FeatureDefinition("game",0x28) : legacy ? FeatureDefinition("game",6) : nil
    }
    public func setGameSound(_ type:UInt8) async throws -> WriteOutcome {
        guard brandSession == nil else { throw ProtocolError.unsupported }
        guard type == 0 || model?.gameTypes.contains(type) == true else { throw ProtocolError.unsupported }
        if type > 0, model?.gameBlocksSpatial == true {
            if state.spatial.map({$0 > 0}) == true { _ = try await setSpatial(0) }
            if state.switches[0x1B] == true { _ = try await setFeature(FeatureDefinition("spatialSound",0x1B),enabled:false) }
        }
        if type > 0, model?.gameBlocksEQ == true, state.eq.map({$0 != 0}) == true {
            _ = try await setEQ(0)
        }
        return try await write(Command.setGameSound,payload:[type,1],read:Command.gameSound) { $0.gameSound == type }
    }
    public func setBass(_ value:UInt8) async throws -> WriteOutcome {
        guard brandSession == nil else { throw ProtocolError.unsupported }
        guard model?.function["bassEngineSupport"].enabled == true, let range=state.bass,
              (range.minimum...range.maximum).contains(value) else { throw ProtocolError.unsupported }
        return try await write(Command.setBass,payload:[range.minimum,range.maximum,value],read:Command.bass) { $0.bass?.current == value }
    }
    public func saveEQ(_ entry:CustomEQEntry) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.saveEQ(entry) }
        if let brandSession { return try await brandSession.saveEQ(entry) }
        guard let model, entry.frequencies == model.customEQFrequencies else { throw ProtocolError.unsupported }
        let previous=state.customEQ
        let previousIDs=Set(previous.map(\.id))
        guard previousIDs.count == previous.count else { throw ProtocolError.invalidPayload }
        if entry.id == 0 {
            guard previous.count < model.customEQMax,entry.minimum == -6,entry.maximum == 6 else { throw ProtocolError.unsupported }
        } else {
            guard let existing=previous.first(where:{$0.id == entry.id}),
                  existing.minimum == entry.minimum, existing.maximum == entry.maximum else { throw ProtocolError.unsupported }
        }
        let payload=try FeatureCodec.customPayload(entry)
        return try await write(Command.setCustomEQ,payload:payload,read:Command.customEQ) { sample in
            let ids=Set(sample.customEQ.map(\.id))
            guard ids.count == sample.customEQ.count else { return false }
            var target=entry.id
            if target == 0 {
                // Zero requests creation. Only the device can assign the new slot.
                guard ids.count == previousIDs.count+1, ids.isSuperset(of:previousIDs),
                      let added=ids.subtracting(previousIDs).first, added != 0 else { return false }
                target=added
            }
            guard let saved=sample.customEQ.first(where:{$0.id == target}) else { return false }
            return saved.name == entry.name && saved.frequencies == entry.frequencies && saved.gains == entry.gains
        }
    }
    public func canOperateHost(_ operation:FeatureCodec.HostOperation, host:RemoteHost?=nil) -> Bool {
        if let additionalSession { return additionalSession.canOperateHost(operation,host:host) }
        if let brandSession { return brandSession.canOperateHost(operation,host:host) }
        let featureType = operation == .priority || operation == .automatic ? "setPriorityDevice" : "connectDisconnectDevice"
        let read:UInt16 = (operation == .priority || operation == .automatic) ? Command.priority : Command.hosts
        guard model?.hostOperationAvailable(featureType,firmware:state.firmwareRevision) == true,
              canWrite(Command.operateHost,reading:read) else { return false }
        if operation == .automatic { return state.automaticPriority != nil }
        guard let host, let latest=state.hosts.first(where:{$0.address == host.address}) else { return false }
        switch operation {
        case .connect:return !latest.current && (latest.connection == 0 || latest.connection == 1)
        case .disconnect:return !latest.current && latest.connected
        case .priority:return latest.connected && state.automaticPriority != nil
        case .automatic:return true
        }
    }
    public func operateHost(_ operation:FeatureCodec.HostOperation, host:RemoteHost?=nil) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.hostAction(operation,host:host) }
        if let brandSession { return try await brandSession.operateHost(operation,host:host) }
        guard canOperateHost(operation,host:host) else { throw ProtocolError.unsupported }
        let p=try FeatureCodec.hostPayload(operation,address:host?.address ?? [])
        let read:UInt16 = (operation == .priority || operation == .automatic) ? Command.priority : Command.hosts
        let token=generation
        _ = try await request(Command.operateHost,payload:p,timeout:3)
        let deadline=Date().addingTimeInterval(3)
        // Host links can settle after ACK. Repeat reads, never the control write.
        repeat {
            try Task.checkCancellation()
            guard generation == token, ready else { throw ProtocolError.disconnected }
            let response=try await request(read,timeout:1.5)
            let valid=read == Command.hosts ? FeatureCodec.remoteHosts(response.payload) != nil : FeatureCodec.hostPriority(response.payload) != nil
            guard valid else { throw ProtocolError.invalidPayload }
            let matches:Bool
            switch operation {
            case .automatic:matches=state.automaticPriority == true
            case .priority:matches=state.automaticPriority == false && state.priorityAddress == host?.address
            case .connect:matches=state.hosts.first(where:{$0.address == host?.address})?.connected == true
            case .disconnect:matches=state.hosts.first(where:{$0.address == host?.address}).map {!$0.connected} ?? true
            }
            if matches {
                let companion=read == Command.hosts ? Command.priority : Command.hosts
                if canQuery(companion) { _ = try? await request(companion,timeout:1) }
                try Task.checkCancellation()
                guard generation == token, ready else { throw ProtocolError.disconnected }
                return .confirmed
            }
            try await Task.sleep(for:.milliseconds(250))
        } while Date() < deadline
        throw ProtocolError.readbackMismatch
    }
    public var canStopFinding:Bool {
        if let xiaomi=additionalSession as? XiaomiSession { return xiaomi.canStopFinding }
        return model?.function["findDevice"].enabled == true && canWrite(Command.find)
    }
    public func find(_ enabled:Bool) async throws -> WriteOutcome {
        if let xiaomi=additionalSession as? XiaomiSession { return try await xiaomi.find(enabled) }
        if let brandSession { return try await brandSession.find(enabled) }
        guard model?.function["findDevice"].enabled == true else { throw ProtocolError.unsupported }
        return try await write(Command.find,payload:[enabled ? 1 : 0],read:nil) { _ in false }
    }
    public func setGesture(_ entry:GestureEntry, action:UInt8) async throws -> WriteOutcome {
        if let additionalSession { return try await additionalSession.setGesture(entry,action:action) }
        guard brandSession == nil else { throw ProtocolError.unsupported }
        let allowed=gestureActions(entry)
        guard entry.mode == 1, allowed.contains(action) else { throw ProtocolError.unsupported }
        if let id=model?.id,OppoRevisions.gestures.contains(id) {
            guard !changingGestures,canWrite(Command.setGestures,reading:Command.gestures) else { throw ProtocolError.unsupported }
            changingGestures=true
            defer { changingGestures=false }
            let epoch=modelEpoch, token=generation
            let fresh=try await request(Command.gestures)
            guard epoch == modelEpoch,token == generation,model?.id == id,
                  let table=OppoRevisions.gestureTable(fresh.payload) else { throw ProtocolError.invalidPayload }
            guard table.count <= 29,table.contains(entry),Set(table.map(\.id)).count == table.count else { throw ProtocolError.invalidPayload }
            let bytes=table.flatMap { [$0.side,$0.mode,$0.gesture,$0.id == entry.id ? action : $0.action] }
            guard OppoRevisions.gestureTable([0,UInt8(table.count)]+bytes) != nil else { throw ProtocolError.invalidPayload }
            return try await write(Command.setGestures,payload:[UInt8(table.count)]+bytes,read:Command.gestures) { sample in
                sample.gestures.count == table.count && table.allSatisfy { item in
                    sample.gestures.first(where:{ $0.id == item.id })?.action == (item.id == entry.id ? action : item.action)
                }
            }
        }
        return try await write(Command.setGestures,payload:[1,entry.side,entry.mode,entry.gesture,action],read:Command.gestures,readPayload:[2,3,1]) { sample in
            sample.gestures.contains { $0.id == entry.id && $0.action == action }
        }
    }
    public func gestureActions(_ entry:GestureEntry) -> [UInt8] {
        if let additionalSession { return additionalSession.gestureActions(entry) }
        guard brandSession == nil else { return [] }
        if let id=model?.id,OppoRevisions.gestures.contains(id) {
            guard state.gestures.contains(entry),entry.mode == 1,[1,2].contains(entry.side),
                  (2...4).contains(entry.gesture) else { return [] }
            return [0,1,3,5,6,11,12]
        }
        guard let control=model?.function["control"].elements.first(where:{$0["action"].int == Int(entry.gesture)}),
              let mask=control["support"].int, mask > 0 else { return [] }
        return [UInt8(0),1,3,5,6,7,0x0A,0x11].filter { mask & (1 << Int($0)) != 0 }
    }
}

// This conformance is internal. LocalSession only creates this link for an
// unlisted product on the exact OPOv1 service with an explicit capability map.
extension DeviceSession: LocalLink {
    private var localOPO: Bool {
        guard ready, family == .oppo, model == nil, overrideID == nil,
              let route = transport.serviceUUID, EarbudFamily.oppo.classicServiceUUIDs.contains(route), state.supportedCommands != nil,
              let product = state.productID, OppoRevisions.shared[product] == nil, product != "000000", product != "FFFFFF" else { return false }
        return true
    }
    func readStatus(initial: Bool) async throws {
        guard localOPO else { throw ProtocolError.unsupported }
        for id in initial ? [Command.firmware, Command.wear, Command.codec] : [Command.battery, Command.wear, Command.codec] {
            if canQuery(id) { _ = try? await query(id, timeout: 1) }
            try Task.checkCancellation()
        }
    }

    func sample(_ key: LocalControl) async throws -> LocalValue {
        guard localOPO, LocalService.opo.controls.contains(key),
              let commands = state.supportedCommands, commands.contains(key.query) else { throw ProtocolError.unsupported }
        let payload: [UInt8]
        switch key {
        case .listening: payload = [1, 1]
        case .spatial, .equalizer: payload = []
        default:
            guard let id = key.feature?.switchID, let flag = try await localSwitches()[id] else {
                throw ProtocolError.invalidPayload
            }
            return .flag(flag)
        }
        let frame = try await query(key.query, payload: payload, timeout: 1.5)
        var fresh = DeviceState()
        fresh.apply(frame)
        guard fresh.observedQueries.contains(key.query), let value = key.value(in: fresh) else {
            throw ProtocolError.invalidPayload
        }
        if case let .mode(mode) = value {
            let p = frame.payload
            guard p.count >= 5, p[1] != 4, p[2] == 1,
                  LocalService.opoNoise[mode]?.report == UInt16(p[3]) | UInt16(p[4]) << 8 else {
                throw ProtocolError.unsupported
            }
        }
        return value
    }

    func localSwitches() async throws -> [UInt8: Bool] {
        guard localOPO else { throw ProtocolError.unsupported }
        let ids = LocalService.opo.controls.compactMap { $0.feature?.switchID }.sorted()
        let frame = try await query(Command.switches, payload: [UInt8(ids.count)] + ids, timeout: 1.5)
        var fresh = DeviceState()
        fresh.apply(frame)
        guard fresh.observedQueries.contains(Command.switches) else { throw ProtocolError.invalidPayload }
        return fresh.switches
    }

    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome {
        guard localOPO, LocalService.opo.accepts(key, value),
              state.supportedCommands?.isSuperset(of: [key.query, key.write]) == true else { throw ProtocolError.unsupported }
        let payload: [UInt8]
        switch value {
        case .mode(let mode):
            guard let option = LocalService.opoNoise[mode] else { throw ProtocolError.unsupported }
            payload = [1, 1] + option.write
        case .preset(let id), .scene(let id): payload = [id]
        case .flag(let on):
            guard let id = key.feature?.switchID, state.switches[id] != nil else { throw ProtocolError.unsupported }
            payload = [id, on ? 1 : 0]
        }
        guard let previous = key.value(in: state), previous != value else { throw ProtocolError.readbackMismatch }
        let token = generation, epoch = modelEpoch
        _ = try await request(key.write, payload: payload)
        // Some headsets acknowledge before applying a setting. Only poll
        // while a complete report still shows the previous value. Errors
        // (including timeouts) are terminal. Never repeat the SET.
        let deadline = ContinuousClock.now.advanced(by: key == .listening ? .seconds(8) : .seconds(2))
        var delay = Duration.milliseconds(150)
        while true {
            try Task.checkCancellation()
            guard generation == token, epoch == modelEpoch, localOPO else { throw ProtocolError.disconnected }
            let report = try await sample(key)
            guard generation == token, epoch == modelEpoch, localOPO else { throw ProtocolError.disconnected }
            if report == value { return .confirmed }
            guard report == previous, ContinuousClock.now.advanced(by: delay) <= deadline else {
                throw ProtocolError.readbackMismatch
            }
            try await Task.sleep(for: delay)
            delay = min(delay * 2, .milliseconds(600))
        }
    }
}
