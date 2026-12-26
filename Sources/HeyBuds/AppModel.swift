import AppKit
import SwiftUI
import Observation
import ServiceManagement
import UserNotifications
import CoreBluetooth
import IOBluetooth
import HeyBudsBluetooth
import HeyBudsProtocol

func L(_ chinese:String,_ english:String) -> String { UserDefaults.standard.string(forKey:"language") == "en" ? english : chinese }

@MainActor @Observable final class AppModel {
    let catalog:ModelCatalog
    let localBatteries: LocalBatteryProfiles
    let localProfiles: LocalProfiles
    private var activeLocal: (id: String, key: String, service: LocalService, peer: String?)?
    @ObservationIgnored private var attached: [String: AttachedBLE] = [:]
    private(set) var learningID: String?
    @ObservationIgnored private let defaults:UserDefaults
    @ObservationIgnored private let services:AppServices
    private(set) var sessionID=UUID()
    var candidates:[DeviceCandidate]=[]
    private(set) var hiddenDevices:[DeviceCandidate]=[]
    @ObservationIgnored private var discovered:[DeviceCandidate]=[]
    private var manualIncluded:Set<String>
    private var manualExcluded:Set<String>
    var selectedID:String? { didSet { defaults.set(selectedID,forKey:"selectedDevice") } }
    var phase="idle"
    var error:String?
    var notice:String?
    var noiseControlHint:String?
    enum Operation: Equatable { case write, refresh, noise(NoiseMode) }
    private(set) var operation: Operation?
    var operationBusy: Bool { operation != nil }
    var pendingNoise: NoiseMode? {
        if case .noise(let target) = operation { return target }
        return nil
    }
    let updater=NativeUpdater()
    var revision=0
    var onStatusChange:(() -> Void)?
    var onDeviceConnected:((DeviceCandidate) -> Void)?
    var onDeviceDisconnected:((DeviceCandidate) -> Void)?
    var onPreviewConnectionTip:(() -> Void)?
    var onOpenAdaptation: ((DeviceCandidate) -> Void)?
    var backgroundMode:Bool {
        didSet { defaults.set(backgroundMode,forKey:"backgroundMode"); onStatusChange?() }
    }
    var connectionTips:Bool {
        didSet { defaults.set(connectionTips,forKey:"connectionTips"); onStatusChange?() }
    }
    var language:String {
        didSet { defaults.set(language,forKey:"language"); revision += 1; updateBatteries(); onStatusChange?() }
    }
    var menuBattery:Bool {
        didSet { defaults.set(menuBattery,forKey:"menuBattery"); onStatusChange?() }
    }
    var autoReconnect:Bool {
        didSet { defaults.set(autoReconnect,forKey:"autoReconnect") }
    }
    var notifyLow:Bool {
        didSet {
            defaults.set(notifyLow,forKey:"notifyLow")
            if notifyLow && !oldValue { maybeNotify(batteryDisplay) }
        }
    }
    var lowThreshold:Int {
        didSet {
            defaults.set(lowThreshold,forKey:"lowThreshold")
            if oldValue != lowThreshold { maybeNotify(batteryDisplay) }
        }
    }
    var appearance:String {
        didSet { defaults.set(appearance,forKey:"appearance") }
    }
    var launchAtLogin=false
    @ObservationIgnored private(set) var session:DeviceSession?
    @ObservationIgnored private var batteryExpiryTask: Task<Void,Never>?
    private(set) var batteryDisplay = BatteryDisplay(model:nil)
    @ObservationIgnored private var connectTask:Task<Void,Never>?
    @ObservationIgnored private var operationTask:Task<Void,Never>?
    @ObservationIgnored private var startupTask:Task<Void,Never>?
    @ObservationIgnored private var scanTask:Task<Bool,Never>?
    @ObservationIgnored private var connectionEventTask:Task<Void,Never>?
    @ObservationIgnored private var connectionEventPending=false
    @ObservationIgnored private var stopObservingOutputs:(() -> Void)?
    @ObservationIgnored private var connectionPresence=ConnectionPresence()
    @ObservationIgnored private var retryTask:Task<Void,Never>?
    @ObservationIgnored private var connectionToken=UUID()
    @ObservationIgnored private var operationToken=UUID()
    @ObservationIgnored private var retryToken=UUID()
    @ObservationIgnored private var audioCloseTask:Task<Void,Never>?
    @ObservationIgnored private var manualDisconnect=false
    @ObservationIgnored private var sleeping=false
    @ObservationIgnored private var stopped=false
    @ObservationIgnored private var retry=0
    private var stalledControlID: String?
    var controlReconnectRequired: Bool {
        selectedID != nil && selectedID == stalledControlID
    }
    private var canAutoReconnect: Bool {
        autoReconnect && !manualDisconnect && !controlReconnectRequired
    }
    @ObservationIgnored private var lowAlerts=LowBatteryAlerts()
    @ObservationIgnored private var history:[String]=[]
    var interactive=false { didSet { session?.interactive=interactive } }

    init(catalog:ModelCatalog,defaults:UserDefaults = .standard,services:AppServices?=nil) {
        self.catalog=catalog;self.defaults=defaults;self.services=services ?? AppServices()
        localBatteries = LocalBatteryProfiles(defaults: defaults)
        localProfiles = LocalProfiles(defaults)
        selectedID=defaults.string(forKey:"selectedDevice")
        backgroundMode=defaults.bool(forKey:"backgroundMode")
        connectionTips=defaults.object(forKey:"connectionTips") as? Bool ?? true
        language=defaults.string(forKey:"language") ?? "zh"
        menuBattery=defaults.bool(forKey:"menuBattery")
        autoReconnect=defaults.object(forKey:"autoReconnect") as? Bool ?? true
        notifyLow=defaults.bool(forKey:"notifyLow")
        lowThreshold=defaults.object(forKey:"lowThreshold") as? Int ?? 20
        appearance=defaults.string(forKey:"appearance") ?? "system"
        manualIncluded=Set(defaults.stringArray(forKey:"manualInclude") ?? [])
        manualExcluded=Set(defaults.stringArray(forKey:"manualExclude") ?? [])
    }
    var candidate:DeviceCandidate? { candidates.first { $0.id == selectedID } }
    var state:DeviceState { _ = revision; return session?.state ?? DeviceState() }
    var model:DeviceModel? {
        _ = revision
        if let session { return session.model }
        guard let candidate else { return nil }
        return candidate.model(in:catalog,override:overrideID)
    }
    var ready:Bool { phase == "ready" && session?.ready == true }
    var connecting:Bool { phase == "connecting" }
    var showsBattery: Bool {
        !ready || session?.canQuery(Command.battery) == true || batteryDisplay.items.contains { $0.reading != nil }
    }
    // The header and connection card use the macOS Bluetooth name, which may be
    // a personal nickname. The protocol model name belongs in Device info.
    var title:String { candidate?.name ?? "HeyBuds" }
    var volume:SystemAudio.VolumeService { services.volume }
    var bluetoothConnected:Bool { !sleeping && (candidate?.audioConnected == true || ready) }
    var transportLabel:String { session?.transport.label ?? "" }
    var knownConnectedDevices:[DeviceCandidate] {
        guard !sleeping else { return [] }
        return candidates.filter { device in
            device.audioConnected && (device.systemAudioOnly || device.family != nil || (device.id == selectedID && session?.model != nil)
                || catalog.family(name:device.name) != nil)
        }
    }
    func usesSystemAudioControls(_ device:DeviceCandidate) -> Bool {
        if device.systemAudioOnly { return true }
        let resolved=(device.id == selectedID ? session?.model : nil) ?? device.model(in:catalog)
        guard let resolved else { return true }
        return resolved.id == resolved.family.rawValue + ":unknown"
    }
    func tipDevice(_ device:DeviceCandidate) -> DeviceCandidate {
        // Keep the last presentation when the system removes a disconnected device.
        var snapshot=device
        snapshot.systemAudioOnly=usesSystemAudioControls(device)
        return snapshot
    }
    var presets:[EQPreset] { model?.presets.filter { $0.available(firmware:state.firmwareRevision) } ?? [] }
    var features:[FeatureDefinition] { _ = revision; return session?.availableFeatures ?? model?.features ?? [] }
    var supportsSpatialAudio:Bool { _ = revision; return session?.supportsSpatialAudio == true }
    var connectionFamily:EarbudFamily? { candidate.flatMap { $0.systemAudioOnly ? nil : ($0.family ?? catalog.family(name:$0.protocolName)) } }
    private func allowsModelOverride(for family:EarbudFamily) -> Bool {
        if family == .xiaomi, let name=candidate?.name, XiaomiProfile.named(name) != nil { return false }
        return family.allowsModelOverride
    }
    var modelOverrideAllowed:Bool? { activeLocal != nil ? false : connectionFamily.map(allowsModelOverride(for:)) }
    var overrideModels:[DeviceModel] {
        guard let family=connectionFamily, allowsModelOverride(for:family) else { return [] }
        return catalog.overrideModels(for:family)
    }
    private var storedOverrideID:String? {
        _ = revision
        return selectedID.flatMap { defaults.string(forKey:"model.\($0)") }
    }
    var overrideWarning:String? {
        guard let stored=storedOverrideID else { return nil }
        let family=connectionFamily
        if family == .xiaomi, !allowsModelOverride(for:.xiaomi) { return nil }
        guard catalog.validOverride(stored,family:family) == nil else { return nil }
        return L("已忽略与当前协议不匹配的旧型号设置，请重新选择。","The saved model does not match this device’s protocol and was ignored. Choose a compatible model.")
    }
    var overrideID:String? {
        get {
            guard let stored=storedOverrideID, let family=connectionFamily, allowsModelOverride(for:family) else { return nil }
            return catalog.validOverride(stored,family:family)
        }
        set {
            guard let selectedID, storedOverrideID != newValue else { return }
            guard connectionFamily != .xiaomi || modelOverrideAllowed != false || newValue == nil else { return }
            guard newValue == nil || catalog.validOverride(newValue,family:connectionFamily) != nil else {
                error=L("请选择同一协议家族的型号。","Choose a model from the same protocol family.");return
            }
            defaults.set(newValue,forKey:"model.\(selectedID)");revision += 1
            if ready || connecting { disconnect(audio:false);connect() }
            else { session?.setModelOverride(newValue) }
        }
    }
    var status:String {
        switch phase {
        case "ready": return L("控制通道就绪","Controls ready")
        case "connecting": return L("正在建立控制通道…","Opening control channel…")
        case "sleeping": return L("电脑已睡眠","Mac is asleep")
        default:
            if let candidate, candidate.systemAudioOnly { return candidate.audioConnected ? L("蓝牙已连接","Bluetooth connected") : L("蓝牙已断开","Bluetooth disconnected") }
            if candidate?.audioConnected == true { return L("音频已连接 · 控制未连接","Audio connected · Controls offline") }
            return candidates.isEmpty ? L("等待耳机","Waiting for earbuds") : L("耳机未连接","Earbuds disconnected")
        }
    }
    private func devicesChanged() {
        guard !stopped, !sleeping else { return }
        connectionEventPending=true
        guard connectionEventTask == nil else { return }
        connectionEventTask=Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.connectionEventTask=nil } }
            while !Task.isCancelled {
                // A scan that started before the notification can return the old route.
                if let earlier=self.scanTask { _=await earlier.value }
                guard !Task.isCancelled else { return }
                let needsFollowUp=self.connectionEventPending
                self.connectionEventPending=false
                guard await self.rescan(), !Task.isCancelled else { return }
                if self.canAutoReconnect, self.learningID == nil, !self.ready, !self.connecting, self.retryTask == nil,
                   let device=self.candidate, device.audioConnected, self.supportsConnection(device) { self.connect(trigger:.systemEvent) }
                // Read immediately, then recheck once the OS has had time to settle.
                // Notifications arriving in the same window share the next scan.
                guard needsFollowUp || self.connectionEventPending else { break }
                do { try await self.services.delay(.milliseconds(300)) } catch { return }
            }
        }
    }
    func start() {
        stopped=false
        let changed:() -> Void = { [weak self] in self?.devicesChanged() }
        services.monitor?.onChange=changed
        stopObservingOutputs?()
        stopObservingOutputs=services.observeOutputs?(changed)
        startupTask?.cancel()
        startupTask=Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.startupTask=nil } }
            guard await self.rescan(), !Task.isCancelled, !self.sleeping, !self.manualDisconnect, !self.controlReconnectRequired,
                  self.connectTask == nil, !self.ready, !self.connecting,
                  let candidate=self.candidate, candidate.audioConnected, self.supportsConnection(candidate) else { return }
            self.connect(trigger:.startup)
        }
    }
    func panelOpened() async {
        let token = connectionToken
        guard await rescan(), token == connectionToken, !stopped, !sleeping,
              canAutoReconnect, learningID == nil, connectTask == nil, !ready, !connecting,
              let candidate, candidate.audioConnected, supportsConnection(candidate) else { return }
        connect(trigger:.panelOpen)
    }
    @discardableResult func rescan() async -> Bool {
        guard !sleeping, !stopped else { return false }
        if let scanTask { return await scanTask.value }
        let task=Task { [weak self] in
            guard !Task.isCancelled, let catalog=self?.catalog, let services=self?.services else { return false }
            let result=await services.discover(catalog)
            guard !Task.isCancelled, let self else { return false }
            self.scanTask=nil
            self.discovered=result
            self.applyDiscoveredDevices()
            return true
        }
        scanTask=task
        return await task.value
    }
    private func cancelScan() {
        scanTask?.cancel()
        scanTask=nil
    }
    private func applyDiscoveredDevices(manualChange:Bool=false) {
        var visible:[DeviceCandidate]=[],hidden:[DeviceCandidate]=[]
        for var device in discovered {
            if device.audioConnected, device.automaticallyVisible, let key = device.controlKey, unlisted(device),
               discovered.filter({ $0.name.caseInsensitiveCompare(device.name) == .orderedSame }).count == 1 {
                if let match = attached[key] {
                    device.addEndpoints(peer: match.key, services: match.services)
                } else if let saved = localProfiles.saved(for: device), let peer = saved.peer {
                    // Only a hint. BLETransport rechecks the unique connected
                    // peripheral, service and characteristic UUIDs before use.
                    device.addEndpoints(peer: peer, services: [saved.service])
                }
            }
            if !manualExcluded.contains(device.id), device.automaticallyVisible || manualIncluded.contains(device.id) {
                visible.append(device)
            } else {
                hidden.append(device)
            }
        }
        // Missing discovery records are transient. Only an explicit visibility
        // change should tear down a live control session, never system audio.
        if manualChange, let selectedID, hidden.contains(where:{ $0.id == selectedID }) {
            disconnect(audio:false)
            self.selectedID=nil
            manualDisconnect=false
            retry=0
            error=nil
        }
        if candidates != visible { candidates=visible }
        if hiddenDevices != hidden { hiddenDevices=hidden }
        if let activeLocal {
            let valid = candidate.map {
                $0.id == activeLocal.id && $0.controlKey == activeLocal.key &&
                $0.localServices.contains(activeLocal.service) && matchesForLearning($0) &&
                (!activeLocal.service.isBLE || $0.blePeer == activeLocal.peer)
            } ?? false
            if !valid {
                disconnect(audio: false)
                manualDisconnect = false
            }
        }
        services.monitor?.watch(visible)
        if !ready, !connecting {
            let connected=knownConnectedDevices
            if candidate?.audioConnected != true,
               let next=connected.first(where:{ !$0.systemAudioOnly }) ?? connected.first {
                selectedID=next.id
            } else if candidate == nil {
                selectedID=visible.first?.id
            }
        }
        // A fresh system connection can try again. Repeated route notifications
        // and panel opens while the same audio link is up must not restart the loop.
        if let stalledControlID, selectedID != stalledControlID || candidate?.audioConnected == false {
            self.stalledControlID = nil
            error = nil
            retry = 0
        }
        updateConnectionPresence(announce:!manualChange)
    }
    func setManualVisibility(_ id:String,visible:Bool) {
        guard discovered.contains(where:{ $0.id == id }), !sleeping, !stopped else { return }
        if visible { manualIncluded.insert(id); manualExcluded.remove(id) }
        else { manualExcluded.insert(id); manualIncluded.remove(id) }
        saveVisibility()
    }
    func resetManualVisibility() {
        guard !sleeping, !stopped else { return }
        manualIncluded.removeAll()
        manualExcluded.removeAll()
        saveVisibility()
    }
    private func saveVisibility() {
        defaults.set(manualIncluded.sorted(),forKey:"manualInclude")
        defaults.set(manualExcluded.sorted(),forKey:"manualExclude")
        applyDiscoveredDevices(manualChange:true)
    }
    var hasManualVisibility:Bool { !manualIncluded.isEmpty || !manualExcluded.isEmpty }
    func isManuallyVisible(_ id:String) -> Bool { manualIncluded.contains(id) }
    func isManuallyHidden(_ id:String) -> Bool { manualExcluded.contains(id) }
    private func updateConnectionPresence(announce:Bool=true) {
        let changes=connectionPresence.update(knownConnectedDevices.map(tipDevice))
        onStatusChange?()
        guard announce, !sleeping, !stopped else { return }
        for device in changes.removed where device.systemAudioOnly { onDeviceDisconnected?(device) }
        for device in changes.added { onDeviceConnected?(device) }
    }
    func select(_ id:String) {
        guard id != selectedID, candidates.contains(where:{ $0.id == id }) else { return }
        disconnect(audio:false); selectedID=id; manualDisconnect=false; retry=0
        stalledControlID = nil
        error=nil
        if let candidate, !supportsConnection(candidate) { onStatusChange?() }
        else { connect(trigger:.selection) }
    }
    private enum ConnectionTrigger:String { case action, startup, systemEvent, panelOpen, selection, retry }
    func connect() {
        connect(trigger:.action)
    }
    private func connect(learning: LocalService?=nil,trigger:ConnectionTrigger) {
        guard !connecting, !sleeping, !stopped else { return }
        guard let candidate else { error=L("先在系统蓝牙设置中配对耳机。","Pair your earbuds in Bluetooth settings first."); return }
        let saved = applicableProfile(candidate)
        let local = learning ?? saved?.service
        let family = connectionFamily
        if let local {
            guard matchesForLearning(candidate), candidate.localServices.contains(local) else { return }
        } else {
            guard !candidate.systemAudioOnly else { return }
            guard family != nil else { error=L("无法识别耳机控制协议。","The earbud control protocol could not be identified.");return }
        }
        if services.hasCompetitor() { error=L("请先退出另一个耳机控制器，再连接 HeyBuds。","Quit the other earbud controller before connecting HeyBuds."); return }
        cancelRetry();connectTask?.cancel();invalidateOperation();sessionID=UUID();session?.close();session=nil
        activeLocal = local.flatMap { route in candidate.controlKey.map { (candidate.id, $0, route, candidate.blePeer) } }
        learningID = learning == nil ? nil : candidate.id
        let token=UUID(); connectionToken=token
        stalledControlID = nil
        manualDisconnect=false; error=nil; notice=nil; noiseControlHint=nil; phase="connecting"; onStatusChange?()
        let override=overrideID
        connectTask=Task { [weak self] in
            guard let self else { return }
            defer { if self.connectionToken == token { self.connectTask=nil } }
            await self.audioCloseTask?.value
            guard !Task.isCancelled, self.connectionToken == token else { return }
            // Retrying controls must leave a working audio connection alone.
            // This profile starts a bounded async SDP query which also brings
            // up the baseband link. Do not block it on a synchronous openConnection.
            let startsWithSDP = family == .xiaomi && XiaomiProfile.named(candidate.protocolName) == .redmi8pro
            if startsWithSDP {
                self.recordDiagnostic("Redmi control start, \(trigger.rawValue), audio connected \(candidate.audioConnected)")
            }
            if !candidate.audioConnected, !startsWithSDP, let address = candidate.classicAddress {
                await self.services.openAudio(address)
            }
            var stalled = false
            var errors:[String]=[]
            let kinds = local.map { [$0.label] } ?? family?.transportKinds(for:candidate.protocolName) ?? []
            for kind in kinds {
                guard !Task.isCancelled, self.connectionToken == token, !self.sleeping, !self.manualDisconnect else { return }
                do {
                    let s: DeviceSession
                    if let local {
                        guard self.matchesForLearning(candidate) else { throw ProtocolError.disconnected }
                        s = try self.services.makeLocalSession(candidate, local, saved?.service == local ? saved : nil, self.catalog)
                    } else if let family {
                        s = try self.services.makeSession(candidate,family,kind,override,self.catalog)
                    } else { throw ProtocolError.unsupported }
                    self.session=s
                    s.interactive=self.interactive
                    var previousModel = s.model?.id
                    s.onChange = { [weak self,weak s] in
                        guard let self, let s, self.session === s else { return }
                        self.revision += 1
                        if self.noiseControlHint != nil, s.state.placement.values.contains(where:{
                            $0 == 3 || ($0 == 7 && s.model?.isT500 != true)
                        }) { self.noiseControlHint=nil }
                        // Only recompute device presence if the resolved model changes.
                        let changed = self.updateBatteries()
                        if previousModel != s.model?.id {
                            previousModel = s.model?.id
                            self.updateConnectionPresence()
                        } else if changed { self.onStatusChange?() }
                    }
                    s.onClose = { [weak self,weak s] reason in
                        guard let self, self.session === s else { return }
                        if startsWithSDP { self.recordDiagnostic("Redmi control channel lost") }
                        self.invalidateOperation();self.sessionID=UUID()
                        self.phase="idle"; self.error=reason; self.revision += 1
                        self.updateBatteries()
                        self.onStatusChange?()
                        // The connection loop owns fallback while open() is in progress.
                        if self.connectTask == nil { self.scheduleReconnect() }
                    }
                    s.onDiagnostic = { [weak self] line in self?.recordDiagnostic(line) }
                    (s.transport as? RFCOMMTransport)?.onDiagnostic = s.onDiagnostic
                    try await s.open()
                    guard !Task.isCancelled, self.connectionToken == token else { s.close(); return }
                    self.cancelRetry();self.phase="ready"; self.retry=0; self.revision += 1
                    self.updateBatteries()
                    self.updateConnectionPresence()
                    await s.initialize()
                    if self.connectionToken == token,!self.ready { self.scheduleReconnect() }
                    return
                } catch {
                    guard !Task.isCancelled, self.connectionToken == token else { return }
                    self.session?.close(); self.session=nil
                    errors.append(AppModel.connectionFailureMessage(kind:kind,error:error))
                    if case let TransportFailure.rfcommStalled(status) = error {
                        stalled = true
                        self.recordDiagnostic("RFCOMM stalled (" + (status.map(String.init) ?? "no status") + ")")
                    } else {
                        self.recordDiagnostic("\(kind) connection failed (\((error as NSError).code))")
                    }
                }
            }
            guard !Task.isCancelled, self.connectionToken == token else { return }
            if stalled { self.stalledControlID = candidate.id }
            self.phase="idle"; self.error=errors.joined(separator:"\n"); self.revision += 1; self.onStatusChange?()
            self.scheduleReconnect()
        }
    }
    /// Connection errors are matched by type, not by their English text, so the
    /// guidance can be reworded or translated without changing detection.
    static func connectionFailureMessage(kind:String,error:Error) -> String {
        guard let failure=error as? TransportFailure else { return "\(kind): \(error.localizedDescription)" }
        switch failure {
        case .rfcommStalled:
            return L("已暂停自动重试。若重试后仍无法控制，请在蓝牙设置中断开并重新连接耳机。",
                     "Automatic retries paused. If retrying fails, disconnect and reconnect in Bluetooth Settings.")
        case .timedOut:
            return L("控制连接超时。请确认耳机在附近，若已连接手机，请先退出手机上的耳机 App 再重试。",
                     "Controls timed out. Keep the earbuds nearby. If also connected to your phone, close its earbuds app and try again.")
        case .unavailable:
            return "\(kind): \(failure.localizedDescription)"
        }
    }
    private func cancelRetry() {
        retryToken=UUID();retryTask?.cancel();retryTask=nil
    }
    private func scheduleReconnect() {
        guard canAutoReconnect,!sleeping,!ready,retryTask == nil,learningID == nil,
              candidate.map(supportsConnection) != false else { return }
        retry += 1
        let delay=min(60,pow(2,Double(min(retry,6))))
        let token=UUID(),connection=connectionToken,device=selectedID
        retryToken=token
        retryTask=Task { [weak self] in
            guard let self else { return }
            do { try await self.services.delay(.seconds(delay)) } catch { return }
            guard !Task.isCancelled,self.retryToken == token else { return }
            let scanned=await self.rescan()
            guard !Task.isCancelled,self.retryToken == token else { return }
            self.retryTask=nil
            guard scanned,self.canAutoReconnect,!self.sleeping,!self.ready,!self.connecting,
                  self.connectionToken == connection else { return }
            // Discovery may select a different connected device. It gets a new attempt.
            if self.selectedID != device { self.retry=0 }
            if self.candidate?.audioConnected == true { self.connect(trigger:.retry) }
        }
    }
    private func invalidateOperation() {
        operationToken=UUID();operationTask?.cancel();operationTask=nil;operation=nil
    }
    func disconnect(audio:Bool) {
        learningID=nil; activeLocal=nil
        manualDisconnect=true;cancelRetry();connectTask?.cancel();connectTask=nil
        connectionToken=UUID()
        invalidateOperation();sessionID=UUID()
        session?.close(); session=nil; phase="idle"; revision += 1; notice=nil; noiseControlHint=nil
        updateBatteries()
        onStatusChange?()
        if audio, let address=candidate?.classicAddress {
            recordDiagnostic("Audio disconnect requested from Bluetooth button")
            audioCloseTask=Task { [services] in await services.closeAudio(address) }
        }
    }
    @ObservationIgnored private var suspendedBeforeSleep=false
    func willSleep() {
        guard !sleeping, !stopped else { return }
        suspendedBeforeSleep=manualDisconnect
        sleeping=true
        connectionEventTask?.cancel(); connectionEventTask=nil
        cancelScan()
        candidates=[]
        disconnect(audio:false)
        phase="sleeping"
        updateConnectionPresence()
    }
    func wake() {
        guard sleeping, !stopped else { return }
        sleeping=false; phase="idle"
        // Respect a manual disconnect that happened before sleep.
        if !suspendedBeforeSleep { manualDisconnect=false }
        let token=connectionToken
        Task { [weak self] in
            guard let self, await self.rescan(), self.connectionToken == token, !self.connecting,
                  self.candidate?.audioConnected == true else { return }
            self.scheduleReconnect()
        }
    }
    func stop() {
        stopped=true
        startupTask?.cancel(); startupTask=nil
        connectionEventTask?.cancel(); connectionEventTask=nil
        cancelScan()
        services.monitor?.stop()
        stopObservingOutputs?(); stopObservingOutputs=nil
        disconnect(audio:false)
    }
    func selectNoise(_ mode: NoiseMode) {
        guard mode != state.noise, model?.noiseOptions.contains(where:{ $0.mode == mode }) == true else { return }
        run(.noise(mode)) { try await $0.setNoise(mode) }
    }
    func findLocalServices(_ device: DeviceCandidate) async -> Bool {
        guard matchesForLearning(device), let address = device.classicAddress else { return false }
        let token = connectionToken
        let completed = await services.refreshServices(address)
        guard !Task.isCancelled, token == connectionToken, matchesForLearning(device) else { return false }
        if let scanTask { _ = await scanTask.value }
        guard !Task.isCancelled, token == connectionToken, await rescan(), matchesForLearning(device) else { return false }
        if let key = device.controlKey, let name = candidate?.name, !name.isEmpty,
           discovered.filter({ $0.name.caseInsensitiveCompare(name) == .orderedSame }).count == 1 {
            let match = await services.attachedServices(name)
            guard !Task.isCancelled, token == connectionToken, matchesForLearning(device), candidate?.name == name else { return false }
            attached[key] = match
            applyDiscoveredDevices()
        }
        return completed
    }

    func learn(_ service: LocalService, for device: DeviceCandidate) {
        guard !stopped, !sleeping, !operationBusy, localSession?.awaitingRestore != true, matchesForLearning(device),
              candidate?.localServices.contains(service) == true else { return }
        disconnect(audio: false)
        connect(learning: service,trigger:.action)
    }

    func saveLocal(_ device: DeviceCandidate) {
        guard ready, !operationBusy, matchesForLearning(device), let local = localSession, !local.busy, !local.awaitingRestore,
              let current = candidate, current.localServices.contains(local.service) else { return }
        localProfiles.set(local.profile, for: current)
        if localProfiles.saved(for: current) == local.profile {
            local.activateSavedProfile()
            learningID = nil
        }
    }

    func finishLearning(_ device: DeviceCandidate) {
        guard device.id == selectedID, device.controlKey == activeLocal?.key else { return }
        guard learningID == device.id || localSession?.busy == true ||
            (localSession != nil && localSession?.profile != localProfiles.saved(for: device)) else {
            localSession?.resetTrial()
            return
        }
        disconnect(audio: false)
        manualDisconnect = false
        if let current = candidate, current.audioConnected, applicableProfile(current) != nil { connect() }
    }

    func removeLocal(_ device: DeviceCandidate) {
        guard device.controlKey != nil else { return }
        if device.controlKey == activeLocal?.key { disconnect(audio: false); manualDisconnect = false }
        localProfiles.set(nil, for: device)
    }

    enum LearningAction { case capture(LocalControl), test }
    func performLearning(_ action: LearningAction, device: DeviceCandidate) {
        guard matchesForLearning(device), let link = localSession, !link.busy,
              candidate?.localServices.contains(link.service) == true else { return }
        run(.write) { [weak self] current in
            guard self?.matchesForLearning(device) == true, current.local === link else { throw ProtocolError.disconnected }
            switch action {
            case .capture(let key): try await link.capture(key)
            case .test: try await link.testNext()
            }
            return nil
        }
    }
    func performRefresh() {
        run(.refresh) { session in await session.refresh(); return nil }
    }
    func perform(_ action:@escaping (DeviceSession) async throws -> WriteOutcome) {
        run(.write) { try await action($0) }
    }
    func checkNoise(_ mode: NoiseMode, completion: @escaping (Bool) -> Void) {
        guard ready, !operationBusy, model?.noiseOptions.contains(where: { $0.mode == mode }) == true,
              canWrite(Command.setNoise, reading: model?.isT500 == true ? nil : Command.noise),
              state.noise?.group != mode.group else { completion(false); return }
        run(.noise(mode), verification: completion) { try await $0.setNoise(mode) }
    }
    private func run(_ kind: Operation, verification: ((Bool) -> Void)? = nil,
                     _ action:@escaping (DeviceSession) async throws -> WriteOutcome?) {
        guard !operationBusy, ready, let session else { return }
        let token=UUID();operationToken=token
        operation=kind; error=nil; notice=nil; noiseControlHint=nil
        operationTask=Task { [weak self,weak session] in
            guard let self else { return }
            defer { if self.operationToken == token { self.operation=nil;self.operationTask=nil } }
            guard let session,!Task.isCancelled,self.operationToken == token,self.session === session else { return }
            do {
                guard let result=try await action(session) else { return }
                guard self.session === session,self.operationToken == token,!Task.isCancelled else { return }
                let feedback=result == .confirmed ? L("已从耳机确认","Confirmed by earbuds") : L("请求已发送，设备未提供状态回读","Request sent; device provides no readback")
                if case .noise(let target) = kind {
                    verification?(result == .confirmed && self.state.noise?.group == target.group)
                    // The confirmed selection already conveys success. Keep any ACK-only
                    // feedback in the reserved noise caption instead of resizing the footer.
                    self.noiseControlHint=result == .confirmed ? nil : feedback
                } else { self.notice=feedback }
            } catch is CancellationError { }
            catch {
                guard self.session === session,self.operationToken == token,!Task.isCancelled else { return }
                verification?(false)
                if case .noise = kind, let hint=self.noiseWearHint(for:error) {
                    self.noiseControlHint=hint
                } else {
                    self.error=L("操作未确认：","Operation unconfirmed: ")+error.localizedDescription
                }
            }
        }
    }
    // Presentation only: keep the existing request and readback behavior unchanged.
    private func noiseWearHint(for error:Error) -> String? {
        guard let issue=error as? ProtocolError else { return nil }
        switch issue { case .rejected,.readbackMismatch:break; default:return nil }
        // Only describe states whose meanings are known; T500 has a different map.
        guard model?.family == .oppo, model?.isT500 != true,
              let left=state.placement[.left], let right=state.placement[.right],
              [UInt8(1),4,5].contains(left), [UInt8(1),4,5].contains(right) else { return nil }
        return L("请佩戴耳机后使用降噪或通透。","Wear your earbuds to use noise cancellation or transparency.")
    }
    func canWrite(_ command:UInt16, reading:UInt16?=nil) -> Bool { !operationBusy && session?.canWrite(command,reading:reading) == true }
    func setNotifications(_ enabled:Bool) {
        if !enabled { notifyLow=false; return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { [weak self] allowed,_ in
            Task { @MainActor in
                self?.notifyLow=allowed
                if !allowed { self?.error=L("通知未获授权，可在系统设置中开启。","Notifications are disabled in System Settings.") }
            }
        }
    }
    // Recheck the earliest expiration without polling or asking the device for data.
    @discardableResult private func updateBatteries() -> Bool {
        let display = BatteryDisplay(model:model,state:ready ? state : DeviceState())
        let previous = batteryDisplay
        guard display != previous else { return false }
        batteryDisplay = display
        if display.nextExpiry != previous.nextExpiry {
            batteryExpiryTask?.cancel()
            batteryExpiryTask = nil
            if let next = display.nextExpiry {
                batteryExpiryTask = Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(max(0,next.timeIntervalSinceNow))) }
                    catch { return }
                    guard !Task.isCancelled, let self else { return }
                    if self.updateBatteries() { self.onStatusChange?() }
                }
            }
        }
        maybeNotify(display)
        return display.menuText != previous.menuText || display.hasEarbudReading != previous.hasEarbudReading
    }
    private func maybeNotify(_ display: BatteryDisplay) {
        guard ready,notifyLow,let device=selectedID else { return }
        for item in display.items {
            guard let reading = item.reading,
                  let identifier = lowAlerts.notificationID(device:device,slot:item.id,reading:reading,threshold:lowThreshold) else { continue }
            let content=UNMutableNotificationContent()
            content.title="HeyBuds"
            content.body="\(item.id.name) · \(reading.percent)%"; content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:identifier,content:content,trigger:nil))
        }
    }
    func setLogin(_ enabled:Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { self.error=error.localizedDescription }
        refreshLoginStatus()
    }
    func refreshLoginStatus() { launchAtLogin=SMAppService.mainApp.status == .enabled }
    func bluetoothSettings() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings")!)
    }
    private func recordDiagnostic(_ line:String) {
        history.append(line)
        if history.count > 80 { history.removeFirst() }
    }
    func exportDiagnostics() {
        let panel=NSSavePanel(); panel.nameFieldStringValue="HeyBuds-diagnostics.json"
        guard panel.runModal() == .OK, let url=panel.url else { return }
        let report:[String:Any]=["app":"HeyBuds", "version":AppIdentity.version, "os":ProcessInfo.processInfo.operatingSystemVersionString,
            "phase":phase,"transport":transportLabel,"catalogModels":catalog.models.count,
            "productID":state.productID ?? "unknown","modelID":model?.id ?? "unknown",
            "firmware":state.firmware ?? "unknown","queries":state.observedQueries.sorted().map{String(format:"%04X",$0)},
            "events":history,"note":"Addresses, device/host names and raw payloads omitted. No hardware certification implied."]
        do { let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]); try data.write(to:url,options:.atomic) }
        catch { self.error=error.localizedDescription }
    }
    func diagnosticSnapshot() -> [String:Any] {
        var value:[String:Any]=["app":"HeyBuds","version":AppIdentity.version,"phase":phase,"transport":transportLabel,
            "timestamp":ISO8601DateFormatter().string(from:Date()),"productID":state.productID ?? "unknown",
            "firmware":state.firmware ?? "unknown","noise":state.noise?.rawValue ?? "unknown",
            "eq":state.eq.map(Int.init) ?? -1,"spatial":state.spatial.map(Int.init) ?? -1,
            "queries":state.observedQueries.sorted().map { String(format:"%04X",$0) },"events":history,
            "bluetoothAuthorization":CBCentralManager.authorization.rawValue,
            "backgroundMode":backgroundMode,"connectionTips":connectionTips,"knownConnectionCount":knownConnectedDevices.count,
            "battery":Dictionary(uniqueKeysWithValues:state.batteries.map { (String($0.key.rawValue),["percent":$0.value.percent,"charging":$0.value.charging ? 1 : 0]) }),
            "note":"Read-only observation; no listening, phone synchronization or sleep/wake certification."]
        if error != nil { value["error"]="See the error message in HeyBuds." }
        return value
    }
}
