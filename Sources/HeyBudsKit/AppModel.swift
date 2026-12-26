import AppKit
import SwiftUI
import Observation
import ServiceManagement
import UserNotifications
import CoreBluetooth
import IOBluetooth
import HeyBudsBluetooth
import HeyBudsProtocol

package func L(_ chinese:String,_ english:String) -> String { UserDefaults.standard.string(forKey:"language") == "en" ? english : chinese }

@MainActor @Observable package final class AppModel {
    package enum Role { case controller, helper }
    private let role: Role
    package let health: HealthCenter

    package func enableHealth(_ enabled: Bool) {
        guard role == .controller else { return }
        health.setEnabled(enabled)
        syncHealth()
    }
    private func syncHealth() {
        guard role == .controller, health.enabled else { return }
        health.attach(sleeping || stopped || pausedForSetup ? nil : candidate,
                      wear: state, t500: model?.isT500 == true)
    }
    @ObservationIgnored private let handoff: ControlHandoff?
    @ObservationIgnored private var resumeControls: (id: String, key: String)?
    @ObservationIgnored private var pausedSelection: (id: String, key: String)?
    private let visibilityDefaults: UserDefaults
    private let recovery: SetupRecovery
    private var setupKey: String?
    @ObservationIgnored private var handoffPending = false
    package var setupResults = SetupResults()
    package var setupMayNeedRestore: Bool { !recovery.pending(setupKey).isEmpty }
    package var pendingRestorations: [LocalControl] { recovery.pending(candidate?.controlKey) }
    package private(set) var pausedForSetup = false
    package private(set) var setupDeviceID: String?
    package var legacyControllerRunning: Bool { services.hasLegacyController() }
    private var storageWarning: String {
        L("无法访问本机适配文件夹，请检查磁盘空间和权限。", "Can’t access local setup files. Check disk space and permissions.")
    }
    private var helperSelectionPinned = false
    package var helperSelectionMissing: Bool { helperSelectionPinned && candidate == nil }
    package var canChooseDevice: Bool { role != .helper || setupDeviceID == nil }
    package let catalog:ModelCatalog
    package let localBatteries: LocalBatteryProfiles
    package let localProfiles: LocalProfiles
    @ObservationIgnored private var activeCompanion: DeviceCandidate?
    private var activeLocal: (id: String, key: String, service: LocalService, peer: String?)?
    @ObservationIgnored private var attached: [String: AttachedBLE] = [:]
    package private(set) var learningID: String?
    @ObservationIgnored private let defaults:UserDefaults
    @ObservationIgnored private let services:AppServices
    package private(set) var sessionID=UUID()
    package var candidates:[DeviceCandidate]=[]
    package private(set) var hiddenDevices:[DeviceCandidate]=[]
    @ObservationIgnored private var discovered:[DeviceCandidate]=[]
    private var manualIncluded:Set<String>
    private var manualExcluded:Set<String>
    package var selectedID:String? { didSet { if role == .controller { defaults.set(selectedID,forKey:"selectedDevice") } } }
    package var phase="idle"
    package var error:String?
    package var notice:String?
    package var noiseControlHint:String?
    package enum Operation: Equatable { case write, refresh, noise(NoiseMode) }
    package private(set) var operation: Operation?
    package var operationBusy: Bool { operation != nil }
    package var pendingNoise: NoiseMode? {
        if case .noise(let target) = operation { return target }
        return nil
    }
    package var revision=0
    package var onStatusChange:(() -> Void)?
    package var onDeviceConnected:((DeviceCandidate) -> Void)?
    package var onDeviceDisconnected:((DeviceCandidate) -> Void)?
    package var onPreviewConnectionTip:(() -> Void)?
    package var backgroundMode:Bool {
        didSet { defaults.set(backgroundMode,forKey:"backgroundMode"); onStatusChange?() }
    }
    package var connectionTips:Bool {
        didSet { defaults.set(connectionTips,forKey:"connectionTips"); onStatusChange?() }
    }
    package var language:String {
        didSet { defaults.set(language,forKey:"language"); revision += 1; updateBatteries(); onStatusChange?() }
    }
    package var menuBattery:Bool {
        didSet { defaults.set(menuBattery,forKey:"menuBattery"); onStatusChange?() }
    }
    package var autoReconnect:Bool {
        didSet { defaults.set(autoReconnect,forKey:"autoReconnect") }
    }
    package var notifyLow:Bool {
        didSet {
            defaults.set(notifyLow,forKey:"notifyLow")
            if notifyLow && !oldValue { maybeNotify(batteryDisplay) }
        }
    }
    package var lowThreshold:Int {
        didSet {
            defaults.set(lowThreshold,forKey:"lowThreshold")
            if oldValue != lowThreshold { maybeNotify(batteryDisplay) }
        }
    }
    package var appearance:String {
        didSet { defaults.set(appearance,forKey:"appearance") }
    }
    package var launchAtLogin=false
    @ObservationIgnored package private(set) var session:DeviceSession?
    @ObservationIgnored private var batteryExpiryTask: Task<Void,Never>?
    package private(set) var batteryDisplay = BatteryDisplay(model:nil)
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
    package var controlReconnectRequired: Bool {
        selectedID != nil && selectedID == stalledControlID
    }
    private var canAutoReconnect: Bool {
        role == .controller && !pausedForSetup && autoReconnect && !manualDisconnect && !controlReconnectRequired
    }
    @ObservationIgnored private var lowAlerts=LowBatteryAlerts()
    @ObservationIgnored private var history:[String]=[]
    package var interactive=false {
        didSet {
            session?.interactive=interactive
            if !interactive { health.endPosture() }
        }
    }

    package init(catalog:ModelCatalog,defaults:UserDefaults = .standard,services:AppServices?=nil,
                 role: Role = .controller, sharedDirectory: URL? = nil, profileDefaults: UserDefaults? = nil) {
        self.role = role
        visibilityDefaults = role == .helper ? (profileDefaults ?? defaults) : defaults
        recovery = SetupRecovery(defaults: profileDefaults ?? defaults, directory: sharedDirectory)
        let services = services ?? AppServices()
        health = HealthCenter(defaults: defaults, controller: role == .controller, observe: services.observeListening)
        handoff = sharedDirectory.map(ControlHandoff.init(directory:))
        self.catalog=catalog;self.defaults=defaults;self.services=services
        localBatteries = LocalBatteryProfiles(defaults: profileDefaults ?? defaults, directory: sharedDirectory)
        localProfiles = LocalProfiles(profileDefaults ?? defaults, directory: sharedDirectory)
        selectedID=role == .controller ? defaults.string(forKey:"selectedDevice") : nil
        backgroundMode=defaults.bool(forKey:"backgroundMode")
        connectionTips=defaults.object(forKey:"connectionTips") as? Bool ?? true
        language=defaults.string(forKey:"language") ?? "zh"
        menuBattery=defaults.bool(forKey:"menuBattery")
        autoReconnect=defaults.object(forKey:"autoReconnect") as? Bool ?? true
        notifyLow=defaults.bool(forKey:"notifyLow")
        lowThreshold=defaults.object(forKey:"lowThreshold") as? Int ?? 20
        appearance=defaults.string(forKey:"appearance") ?? "system"
        manualIncluded=Set(visibilityDefaults.stringArray(forKey:"manualInclude") ?? [])
        manualExcluded=Set(visibilityDefaults.stringArray(forKey:"manualExclude") ?? [])
    }
    package var candidate:DeviceCandidate? { candidates.first { $0.id == selectedID } }
    package var state:DeviceState { _ = revision; return session?.state ?? DeviceState() }
    package var model:DeviceModel? {
        _ = revision
        if let session { return session.model }
        guard let candidate else { return nil }
        return candidate.model(in:catalog,override:overrideID)
    }
    package var ready:Bool { phase == "ready" && session?.ready == true }
    package var connecting:Bool { phase == "connecting" }
    package var showsBattery: Bool {
        !ready || session?.canQuery(Command.battery) == true || batteryDisplay.items.contains { $0.reading != nil }
    }
    // The header and connection card use the macOS Bluetooth name, which may be
    // a personal nickname. The protocol model name belongs in Device info.
    package var title:String { candidate?.name ?? "HeyBuds" }
    package var volume:SystemAudio.VolumeService { services.volume }
    package var bluetoothConnected:Bool { !sleeping && (candidate?.audioConnected == true || ready) }
    package var transportLabel:String { session?.transport.label ?? "" }
    package var knownConnectedDevices:[DeviceCandidate] {
        guard !sleeping else { return [] }
        return candidates.filter { device in
            device.audioConnected && (device.systemAudioOnly || device.family != nil || (device.id == selectedID && session?.model != nil)
                || catalog.family(name:device.name) != nil)
        }
    }
    package func usesSystemAudioControls(_ device:DeviceCandidate) -> Bool {
        if device.systemAudioOnly { return true }
        let resolved=(device.id == selectedID ? session?.model : nil) ?? device.model(in:catalog)
        guard let resolved else { return true }
        return resolved.id == resolved.family.rawValue + ":unknown"
    }
    package func tipDevice(_ device:DeviceCandidate) -> DeviceCandidate {
        // Keep the last presentation when the system removes a disconnected device.
        var snapshot=device
        snapshot.systemAudioOnly=usesSystemAudioControls(device)
        return snapshot
    }
    package var presets:[EQPreset] { model?.presets.filter { $0.available(firmware:state.firmwareRevision) } ?? [] }
    package var features:[FeatureDefinition] { _ = revision; return session?.availableFeatures ?? model?.features ?? [] }
    package var supportsSpatialAudio:Bool { _ = revision; return session?.supportsSpatialAudio == true }
    package var connectionFamily:EarbudFamily? { candidate.flatMap { $0.systemAudioOnly ? nil : ($0.family ?? catalog.family(name:$0.protocolName)) } }
    private func allowsModelOverride(for family:EarbudFamily) -> Bool {
        if family == .xiaomi, let name=candidate?.name, XiaomiProfile.named(name) != nil { return false }
        return family.allowsModelOverride
    }
    package var modelOverrideAllowed:Bool? { activeLocal != nil ? false : connectionFamily.map(allowsModelOverride(for:)) }
    package var overrideModels:[DeviceModel] {
        guard let family=connectionFamily, allowsModelOverride(for:family) else { return [] }
        return catalog.overrideModels(for:family)
    }
    private var storedOverrideID:String? {
        _ = revision
        return selectedID.flatMap { defaults.string(forKey:"model.\($0)") }
    }
    package var overrideWarning:String? {
        guard let stored=storedOverrideID else { return nil }
        let family=connectionFamily
        if family == .xiaomi, !allowsModelOverride(for:.xiaomi) { return nil }
        guard catalog.validOverride(stored,family:family) == nil else { return nil }
        return L("已忽略与当前协议不匹配的旧型号设置，请重新选择。","The saved model does not match this device’s protocol and was ignored. Choose a compatible model.")
    }
    package var overrideID:String? {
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
    package var status:String {
        if pausedForSetup { return L("正在使用 HeySound Helper","Setup in progress in HeySound Helper") }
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
    package func start() {
        stopped=false
        if role == .controller {
            handoff?.observe { [weak self] in self?.updateHandoff() }
            updateHandoff()
        }
        let changed:() -> Void = { [weak self] in self?.devicesChanged() }
        services.monitor?.onChange=changed
        stopObservingOutputs?()
        stopObservingOutputs=services.observeOutputs?(changed)
        startupTask?.cancel()
        startupTask=Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.startupTask=nil } }
            guard await self.rescan(), self.role == .controller, !self.pausedForSetup, !Task.isCancelled, !self.sleeping, !self.manualDisconnect, !self.controlReconnectRequired,
                  self.connectTask == nil, !self.ready, !self.connecting,
                  let candidate=self.candidate, candidate.audioConnected, self.supportsConnection(candidate) else { return }
            self.connect(trigger:.startup)
        }
    }
    package func panelOpened() async {
        updateHandoff()
        let token = connectionToken
        guard await rescan(), token == connectionToken, !stopped, !sleeping,
              canAutoReconnect, learningID == nil, connectTask == nil, !ready, !connecting,
              let candidate, candidate.audioConnected, supportsConnection(candidate) else { return }
        connect(trigger:.panelOpen)
    }
    @discardableResult package func rescan() async -> Bool {
        guard !sleeping, !stopped, !Task.isCancelled else { return false }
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
        if role == .helper {
            manualIncluded = Set(visibilityDefaults.stringArray(forKey:"manualInclude") ?? [])
            manualExcluded = Set(visibilityDefaults.stringArray(forKey:"manualExclude") ?? [])
        }
        var visible:[DeviceCandidate]=[],hidden:[DeviceCandidate]=[]
        var names: [String: Int] = [:]
        let identities = discovered.map(\.bleNameKey)
        for key in identities { names[key, default: 0] += 1 }
        for (index, original) in discovered.enumerated() {
            var device = original
            device.ambiguousBLE = names[identities[index], default: 0] > 1
            if !device.ambiguousBLE, device.audioConnected, device.automaticallyVisible, let key = device.controlKey, unlisted(device) {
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
        if let original = activeCompanion, candidate?.stillMatchesCompanion(original) != true {
            let ambiguous = candidate?.ambiguousBLE == true
            disconnect(audio: false)
            manualDisconnect = false
            if ambiguous {
                stalledControlID = original.id
                error = Self.connectionFailureMessage(kind: "BLE", error: TransportFailure.ambiguousPeer)
            }
        } else if let candidate, candidate.ambiguousBLE, session?.transport is BLETransport {
            disconnect(audio: false)
            manualDisconnect = false
            stalledControlID = candidate.id
            error = Self.connectionFailureMessage(kind: "BLE", error: TransportFailure.ambiguousPeer)
        }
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
        if !ready, !connecting, setupDeviceID == nil, !helperSelectionPinned {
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
    package func setManualVisibility(_ id:String,visible:Bool) {
        guard discovered.contains(where:{ $0.id == id }), !sleeping, !stopped else { return }
        if visible { manualIncluded.insert(id); manualExcluded.remove(id) }
        else { manualExcluded.insert(id); manualIncluded.remove(id) }
        saveVisibility()
    }
    package func resetManualVisibility() {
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
    package var hasManualVisibility:Bool { !manualIncluded.isEmpty || !manualExcluded.isEmpty }
    package func isManuallyVisible(_ id:String) -> Bool { manualIncluded.contains(id) }
    package func isManuallyHidden(_ id:String) -> Bool { manualExcluded.contains(id) }
    private func updateConnectionPresence(announce:Bool=true) {
        syncHealth()
        let changes=connectionPresence.update(knownConnectedDevices.map(tipDevice))
        onStatusChange?()
        guard announce, !sleeping, !stopped else { return }
        for device in changes.removed where device.systemAudioOnly { onDeviceDisconnected?(device) }
        for device in changes.added { onDeviceConnected?(device) }
    }
    package func select(_ id:String) {
        guard canChooseDevice, candidates.contains(where:{ $0.id == id }) else { return }
        if role == .helper { helperSelectionPinned = true }
        guard id != selectedID else { return }
        disconnect(audio:false); selectedID=id; manualDisconnect=false; retry=0
        syncHealth()
        stalledControlID = nil
        error=nil
        if role == .helper { return }
        if pausedForSetup {
            // An explicit selection replaces the suspended connection. A
            // discovery-driven selection never inherits this permission.
            resumeControls = selectionIdentity
            return
        }
        if let candidate, !supportsConnection(candidate) { onStatusChange?() }
        else { connect(trigger:.selection) }
    }
    private enum ConnectionTrigger:String { case action, startup, systemEvent, panelOpen, selection, retry, handoff }
    package func connect() {
        connect(trigger:.action)
    }
    private func connect(learning: LocalService?=nil,trigger:ConnectionTrigger) {
        guard !connecting, !sleeping, !stopped, !pausedForSetup else { return }
        if role == .helper {
            guard let setupDeviceID, selectedID == setupDeviceID, candidate?.audioConnected == true,
                  handoff?.hasControl != false else { return }
        }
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
        if let handoff, role == .controller {
            if handoff.requested { updateHandoff(); return }
            guard handoff.takeControl() else {
                error = handoff.storageUnavailable ? storageWarning :
                    L("其他应用正在使用耳机控制通道。","The control channel is in use by another app.")
                return
            }
        }
        cancelRetry();connectTask?.cancel();invalidateOperation();sessionID=UUID();session?.close();session=nil
        activeCompanion = nil
        activeLocal = local.flatMap { route in candidate.controlKey.map { (candidate.id, $0, route, candidate.blePeer) } }
        learningID = learning == nil ? nil : candidate.id
        let token=UUID(); connectionToken=token
        stalledControlID = nil
        manualDisconnect=false; error=nil; notice=nil; noiseControlHint=nil; phase="connecting"; onStatusChange?()
        let override=overrideID
        connectTask=Task { [weak self] in
            guard let self else { return }
            defer {
                if self.connectionToken == token {
                    self.connectTask=nil
                    if !self.ready, self.role == .controller { self.handoff?.releaseControl() }
                }
            }
            await self.audioCloseTask?.value
            guard !Task.isCancelled, self.connectionToken == token else { return }
            // Retrying controls must leave a working audio connection alone.
            // This profile starts a bounded async SDP query which also brings
            // up the baseband link. Do not block it on a synchronous openConnection.
            let startsWithSDP = family == .xiaomi && XiaomiProfile.named(candidate.protocolName)?.needsFreshFD2D == true
            if startsWithSDP {
                self.recordDiagnostic("Redmi control start, \(trigger.rawValue), audio connected \(candidate.audioConnected)")
            }
            if self.role == .controller, !candidate.audioConnected, !startsWithSDP, let address = candidate.classicAddress {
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
                        var current = candidate
                        if kind == "BLE" {
                            if !candidate.audioConnected { _ = await self.rescan() }
                            guard !Task.isCancelled, self.connectionToken == token, let refreshed = self.candidate,
                                  refreshed.id == candidate.id, refreshed.protocolName == candidate.protocolName,
                                  refreshed.family == candidate.family else { throw ProtocolError.disconnected }
                            if refreshed.ambiguousBLE { throw TransportFailure.ambiguousPeer }
                            current = refreshed
                        }
                        s = try self.services.makeSession(current,family,kind,override,self.catalog)
                        if kind == "BLE", [.qcy, .baseus, .bowersWilkins, .vivo].contains(family) {
                            self.activeCompanion = current
                        }
                    } else { throw ProtocolError.unsupported }
                    self.session=s
                    s.interactive=self.interactive
                    var previousModel = s.model?.id
                    s.onChange = { [weak self,weak s] in
                        guard let self, let s, self.session === s else { return }
                        self.revision += 1
                        if self.health.enabled { self.health.updateWear(s.state, t500: s.model?.isT500 == true) }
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
                        self.activeCompanion = nil
                        self.invalidateOperation();self.sessionID=UUID()
                        self.phase="idle"; self.error=reason; self.revision += 1
                        self.updateBatteries()
                        self.onStatusChange?()
                        // The connection loop owns fallback while open() is in progress.
                        if self.connectTask == nil {
                            if self.role == .controller { self.handoff?.releaseControl() }
                            self.scheduleReconnect()
                        }
                    }
                    s.onDiagnostic = { [weak self] line in self?.recordDiagnostic(line) }
                    (s.transport as? RFCOMMTransport)?.onDiagnostic = s.onDiagnostic
                    try await s.open()
                    guard !Task.isCancelled, self.connectionToken == token else { s.close(); return }
                    self.cancelRetry();self.phase="ready"; self.retry=0; self.revision += 1
                    self.updateBatteries()
                    self.updateConnectionPresence()
                    if self.role == .helper { self.setupResults.connected(app: self) }
                    if self.role == .helper, s.local != nil {
                        // A readable connection is a useful first checkpoint by itself.
                        if self.localProfiles.saved(for: candidate) == nil { self.checkpoint(candidate) }
                        return
                    }
                    await s.initialize()
                    if self.connectionToken == token,!self.ready { self.scheduleReconnect() }
                    return
                } catch {
                    guard !Task.isCancelled, self.connectionToken == token else { return }
                    self.activeCompanion = nil
                    self.session?.close(); self.session=nil
                    errors.append(AppModel.connectionFailureMessage(kind:kind,error:error))
                    if case TransportFailure.ambiguousPeer = error {
                        stalled = true
                    } else if case let TransportFailure.rfcommStalled(status) = error {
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
    package static func connectionFailureMessage(kind:String,error:Error) -> String {
        guard let failure=error as? TransportFailure else { return "\(kind): \(error.localizedDescription)" }
        switch failure {
        case .ambiguousPeer:
            return L("有多个蓝牙设备与这款耳机匹配，已暂停控制。请区分设备后重试。",
                     "More than one device matches these headphones. Resolve the duplicate and try again.")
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
        dualTrial = nil
        operationToken=UUID();operationTask?.cancel();operationTask=nil;operation=nil
    }
    package func disconnect(audio:Bool) {
        learningID=nil; activeLocal=nil; activeCompanion=nil
        manualDisconnect=true;cancelRetry();connectTask?.cancel();connectTask=nil
        connectionToken=UUID()
        invalidateOperation();sessionID=UUID()
        session?.close(); session=nil; phase="idle"; revision += 1; notice=nil; noiseControlHint=nil
        updateBatteries()
        onStatusChange?()
        if role == .controller { handoff?.releaseControl() }
        if role == .controller, audio, !pausedForSetup, let address=candidate?.classicAddress {
            recordDiagnostic("Audio disconnect requested from Bluetooth button")
            audioCloseTask=Task { [services] in await services.closeAudio(address) }
        }
    }
    @ObservationIgnored private var suspendedBeforeSleep=false
    package func willSleep() {
        guard !sleeping, !stopped else { return }
        suspendedBeforeSleep=manualDisconnect
        sleeping=true
        connectionEventTask?.cancel(); connectionEventTask=nil
        cancelScan()
        candidates=[]
        disconnect(audio:false)
        endSetup()
        phase="sleeping"
        updateConnectionPresence()
    }
    package func wake() {
        guard sleeping, !stopped else { return }
        sleeping=false; phase="idle"
        updateHandoff()
        // Respect a manual disconnect that happened before sleep.
        if !suspendedBeforeSleep { manualDisconnect=false }
        let token=connectionToken
        Task { [weak self] in
            guard let self, await self.rescan(), self.connectionToken == token, !self.connecting,
                  self.candidate?.audioConnected == true else { return }
            self.scheduleReconnect()
        }
    }
    package func stop() {
        stopped=true
        syncHealth()
        handoff?.stopObserving()
        startupTask?.cancel(); startupTask=nil
        connectionEventTask?.cancel(); connectionEventTask=nil
        cancelScan()
        services.monitor?.stop()
        stopObservingOutputs?(); stopObservingOutputs=nil
        disconnect(audio:false)
        endSetup()
    }
    private var selectionIdentity: (id: String, key: String)? {
        guard let candidate, let key = candidate.controlKey else { return nil }
        return (candidate.id, key)
    }

    /// Recheck the lock on launch, wake and panel open as well as the notification.
    func updateHandoff() {
        guard role == .controller, let handoff, !stopped else { return }
        handoffPending = false
        if handoff.requested {
            guard !pausedForSetup else { return }
            // Let a user-initiated change finish its readback before giving
            // the radio to Helper. Its bounded wait also handles a stalled app.
            if operationBusy && operation != .refresh { handoffPending = true; return }
            pausedForSetup = true
            syncHealth()
            pausedSelection = selectionIdentity
            resumeControls = ready || connecting || retryTask != nil ? pausedSelection : nil
            let manual = manualDisconnect
            disconnect(audio: false)
            manualDisconnect = manual
            return
        }
        let previous = candidate.flatMap(localProfiles.saved)
        let changed = localProfiles.reload()
        localBatteries.reload()
        recovery.reload()
        guard pausedForSetup || changed else { return }
        let suspended = resumeControls
        let original = pausedForSetup ? pausedSelection : selectionIdentity
        let changedForSelected = changed && previous != candidate.flatMap(localProfiles.saved)
        pausedSelection = nil
        resumeControls = nil
        pausedForSetup = false
        if changedForSelected, activeLocal != nil {
            disconnect(audio: false)
            manualDisconnect = false
        }
        let token = connectionToken
        Task { [weak self] in
            guard let self, await self.rescan(), !Task.isCancelled, token == self.connectionToken,
                  !self.pausedForSetup, !self.sleeping, !self.stopped, !self.manualDisconnect,
                  !self.connecting, !self.ready, !self.controlReconnectRequired,
                  let current = self.candidate, current.audioConnected, self.supportsConnection(current) else { return }
            func matches(_ selection: (id:String,key:String)?) -> Bool {
                guard let selection else { return false }
                return current.id == selection.id && current.controlKey == selection.key
            }
            guard self.canAutoReconnect || matches(suspended) || (changedForSelected && matches(original)) else { return }
            self.connect(trigger: .handoff)
        }
    }

    package func beginSetup(_ device: DeviceCandidate) async -> Bool {
        guard role == .helper, setupDeviceID == nil, !sleeping, !stopped, !Task.isCancelled,
              candidate?.id == device.id, let key = device.controlKey, candidate?.controlKey == key,
              candidate?.audioConnected == true, device.audioConnected, device.automaticallyVisible else { return false }
        if services.hasLegacyController() {
            error = L("请先退出旧版 HeyBuds，或更新至 1.4 后再测试。","Quit older versions of HeyBuds or update to 1.4 before testing.")
            return false
        }
        setupDeviceID = device.id
        if let handoff, !(await handoff.beginSetup()) {
            if !Task.isCancelled, setupDeviceID == device.id {
                setupDeviceID = nil
                error = handoff.storageUnavailable ? storageWarning :
                    L("控制通道正被占用。请退出旧版 HeyBuds 或其他耳机控制器，再试一次。",
                          "Controls are busy. Quit older versions of HeyBuds or other controllers and retry.")
            }
            return false
        }
        guard !Task.isCancelled, setupDeviceID == device.id else { return false }
        localProfiles.reload()
        localBatteries.reload()
        recovery.reload()
        setupKey = device.controlKey
        guard await rescan(), !Task.isCancelled, setupDeviceID == device.id, !legacyControllerRunning,
              let current = candidate, current.audioConnected, current.controlKey == device.controlKey,
              current.automaticallyVisible else {
            if !Task.isCancelled { endSetup() }
            return false
        }
        return true
    }

    package func endSetup() {
        guard role == .helper, setupDeviceID != nil else { return }
        setupDeviceID = nil
        setupKey = nil
        recovery.endTrial()
        disconnect(audio: false)
        attached.removeAll()
        handoff?.endSetup()
    }

    package func selectNoise(_ mode: NoiseMode) {
        guard mode != state.noise, model?.noiseOptions.contains(where:{ $0.mode == mode }) == true else { return }
        run(.noise(mode)) { try await $0.setNoise(mode) }
    }
    package func findLocalServices(_ device: DeviceCandidate) async -> Bool {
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

    package func learn(_ service: LocalService, for device: DeviceCandidate) {
        guard !stopped, !sleeping, !operationBusy, localSession?.awaitingRestore != true, matchesForLearning(device),
              candidate?.localServices.contains(service) == true else { return }
        disconnect(audio: false)
        connect(learning: service,trigger:.action)
    }

    /// Commit on the same actor turn as a completed round trip. Stopping later
    /// must not depend on a view callback or on another live Bluetooth read.
    @discardableResult package func checkpoint(_ device: DeviceCandidate, replace: Bool = false) -> Bool {
        guard role == .helper, setupDeviceID == device.id, ready, matchesForLearning(device),
              let current = candidate, let local = localSession, !local.busy, !local.awaitingRestore,
              current.localServices.contains(local.service), !Task.isCancelled else { return false }
        if let existing = localProfiles.saved(for: current), !replace {
            guard local.profile.includes(existing) else {
                error = L("已保留原适配。确认替换后才会保存新的配置。", "Your previous setup is intact. Confirm before replacing it.")
                return false
            }
            if existing == local.profile { return true }
        }
        guard localProfiles.set(local.profile, for: current) else {
            error = L("保存失败。请检查可用空间和文件权限后重试。", "Couldn’t save. Check disk space and permissions, then retry.")
            return false
        }
        error = nil
        return true
    }

    package func removeLocal(_ device: DeviceCandidate) {
        guard device.controlKey != nil else { return }
        guard localProfiles.set(nil, for: device) else {
            error = L("无法移除适配，请检查文件权限。","Couldn’t remove this setup. Check file permissions.")
            return
        }
        if device.controlKey == activeLocal?.key { disconnect(audio: false); manualDisconnect = false }
    }

    private func setupBinding(_ device: DeviceCandidate) -> String? {
        guard role == .helper, !stopped, !sleeping, handoff?.hasControl != false,
              setupDeviceID == device.id, let setupKey, setupKey == device.controlKey,
              candidate?.controlKey == setupKey, candidate?.id == device.id else { return nil }
        return setupKey
    }

    private func noteTest(_ control: LocalControl, device: DeviceCandidate) throws {
        guard role == .helper else { return }
        guard !legacyControllerRunning, let key = setupBinding(device) else { throw ProtocolError.disconnected }
        try recovery.begin(control,device:key)
    }

    @discardableResult private func finishTest(_ control: LocalControl, device: DeviceCandidate, manual: Bool = false) -> Bool {
        guard role == .helper else { return true }
        guard let key = setupBinding(device) else { return false }
        do {
            try recovery.restored(control,device:key,manual:manual)
            return true
        } catch {
            self.error = L("无法移除恢复提醒，请检查文件权限。","Couldn’t clear the reminder. Check file permissions.")
            return false
        }
    }

    package func acknowledgeRecovery(_ control: LocalControl, device: DeviceCandidate) {
        guard !operationBusy, localSession?.awaitingRestore != true,
              pendingRestorations.contains(control), finishTest(control,device:device,manual:true) else { return }
        error = nil
    }

    package func didRestoreManually() {
        guard !operationBusy, let link = localSession, case .restore(let control,_,_) = link.trial,
              let device = candidate, finishTest(control,device:device,manual:true) else { return }
        link.resetTrial(manuallyRestored: true)
        error = nil
    }

    package enum LearningAction {
        case capture(LocalControl, expectedMode: NoiseMode? = nil), test
    }
    package func performLearning(_ action: LearningAction, device: DeviceCandidate) {
        guard matchesForLearning(device), let link = localSession, !link.busy,
              candidate?.localServices.contains(link.service) == true else { return }
        let kind: Operation
        switch action {
        case .capture: kind = .refresh
        case .test: kind = .write
        }
        run(kind) { [weak self] current in
            guard self?.matchesForLearning(device) == true, current.local === link else { throw ProtocolError.disconnected }
            switch action {
            case .capture(let key, let expected):
                do { try await link.capture(key, expectedMode: expected) }
                catch ProtocolError.readbackMismatch where expected != nil {
                    self?.error = L("读数与所选模式不符或没有变化。请在耳机上切换后重新记录。",
                                    "The reading didn’t match or hasn’t changed. Switch modes on the headphones and record again.")
                }
            case .test:
                let trial = link.trial
                do {
                    try await link.testNext { [weak self] control in
                        guard let self, self.localSession === link, self.matchesForLearning(device) else { throw ProtocolError.disconnected }
                        try self.noteTest(control,device:device)
                        if self.role == .helper, case .test(_, let target, let restore) = trial {
                            self.setupResults.record(control, [target, restore], "stopped")
                        }
                    }
                } catch {
                    if let self, self.role == .helper, self.localSession === link, !Task.isCancelled {
                        switch trial {
                        case .test(let key, let first, let second):
                            self.setupResults.record(key, [first, second], "failed")
                        case .restore(let key, let first, let second):
                            self.setupResults.record(key, [first, second], "restoreFailed")
                        default: break
                        }
                    }
                    throw error
                }
                if case .passed(let control) = link.trial, let self, self.role == .helper, self.localSession === link {
                    self.checkpoint(device)
                    self.finishTest(control,device:device)
                    if case .restore(_, let target, let original) = trial {
                        self.setupResults.record(control, [target, original], "passed")
                    }
                }
            }
            return nil
        }
    }
    package func performRefresh() {
        run(.refresh) { session in await session.refresh(); return nil }
    }
    package func perform(_ action:@escaping (DeviceSession) async throws -> WriteOutcome) {
        run(.write) { try await action($0) }
    }
    private var dualTrial: (session: UUID, model: String, original: Bool)?
    package var builtInDual: Bool? {
        let feature = FeatureDefinition("dual", 0x11)
        guard role == .helper, ready, localSession == nil, let device = candidate,
              setupBinding(device) != nil, device.audioConnected, !device.systemAudioOnly,
              let model, model.family == connectionFamily,
              // A legacy Xiaomi fallback only knows the game-mode switch.
              model.family != .xiaomi || XiaomiProfile.named(device.protocolName) != nil,
              overrideID == nil || device.model(in: catalog)?.id == model.id,
              catalog.model(id: model.id) != nil, !model.raw["familyOnly"].enabled,
              features.contains(feature), session?.canSetFeature(feature) == true else { return nil }
        return state.switches[feature.switchID]
    }

    package func checkDual(from initial: Bool, restoring: Bool, completion: @escaping (Bool) -> Void) {
        guard !operationBusy, let device = candidate, builtInDual == initial, let id = model?.id,
              restoring ? (dualTrial?.session == sessionID && dualTrial?.model == id &&
                           dualTrial?.original == !initial && pendingRestorations.contains(.dual))
                        : pendingRestorations.isEmpty else { completion(false); return }
        let feature = FeatureDefinition("dual", 0x11)
        run(.write, verification: { [weak self] confirmed in
            guard let self else { return }
            let exact = confirmed && self.builtInDual == !initial
            self.dualTrial = exact && !restoring ? (self.sessionID, id, initial) : nil
            if exact && restoring { self.finishTest(.dual, device: device) }
            self.setupResults.record(.dual, [], exact ? (restoring ? "passed" : "stopped") : (restoring ? "restoreFailed" : "failed"))
            completion(exact)
        }) { [weak self] session in
            guard let self, self.builtInDual == initial, self.model?.id == id else { throw ProtocolError.disconnected }
            if !restoring {
                try self.noteTest(.dual, device: device)
                self.setupResults.record(.dual, [], "stopped")
            }
            return try await session.setFeature(feature, enabled: !initial)
        }
    }

    package func checkNoise(_ mode: NoiseMode, from initial: NoiseMode, restoring: Bool, completion: @escaping (Bool) -> Void) {
        guard ready, !operationBusy, model?.noiseOptions.contains(where: { $0.mode == mode }) == true,
              canWrite(Command.setNoise, reading: model?.isT500 == true ? nil : Command.noise),
              state.noise == initial, initial.group != mode.group else { completion(false); return }
        guard let device = candidate, role != .helper || (setupBinding(device) != nil &&
                (restoring ? pendingRestorations.contains(.listening) : pendingRestorations.isEmpty))
        else { completion(false); return }
        run(.noise(mode), verification: { [weak self] confirmed in
            let exact = confirmed && self?.state.noise == mode
            if exact && restoring { self?.finishTest(.listening,device:device) }
            if self?.role == .helper {
                self?.setupResults.record(.listening, [.mode(initial), .mode(mode)],
                                          exact ? (restoring ? "passed" : "stopped") : (restoring ? "restoreFailed" : "failed"))
            }
            completion(exact)
        }) { [weak self] session in
            guard let self else { throw ProtocolError.disconnected }
            guard self.state.noise == initial else { throw ProtocolError.readbackMismatch }
            if !restoring {
                try self.noteTest(.listening,device:device)
                if self.role == .helper { self.setupResults.record(.listening, [.mode(initial), .mode(mode)], "stopped") }
            }
            return try await session.setNoise(mode)
        }
    }
    private func run(_ kind: Operation, verification: ((Bool) -> Void)? = nil,
                     _ action:@escaping (DeviceSession) async throws -> WriteOutcome?) {
        guard !operationBusy, ready, let session else { return }
        if role == .helper, legacyControllerRunning {
            error = L("请退出旧版 HeyBuds 后重新测试。", "Quit the older HeyBuds app and retry.")
            verification?(false)
            return
        }
        let token=UUID();operationToken=token
        operation=kind; error=nil; notice=nil; noiseControlHint=nil
        operationTask=Task { [weak self,weak session] in
            guard let self else { return }
            defer {
                if self.operationToken == token {
                    self.operation = nil
                    self.operationTask = nil
                    if self.handoffPending { self.updateHandoff() }
                }
            }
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
                } else {
                    verification?(result == .confirmed)
                    self.notice=feedback
                }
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
    package func canWrite(_ command:UInt16, reading:UInt16?=nil) -> Bool { !operationBusy && session?.canWrite(command,reading:reading) == true }
    package func setNotifications(_ enabled:Bool) {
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
        guard role == .controller,ready,notifyLow,let device=selectedID else { return }
        for item in display.items {
            guard let reading = item.reading,
                  let identifier = lowAlerts.notificationID(device:device,slot:item.id,reading:reading,threshold:lowThreshold) else { continue }
            let content=UNMutableNotificationContent()
            content.title="HeyBuds"
            content.body="\(item.id.name) · \(reading.percent)%"; content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:identifier,content:content,trigger:nil))
        }
    }
    package func setLogin(_ enabled:Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { self.error=error.localizedDescription }
        refreshLoginStatus()
    }
    package func refreshLoginStatus() { launchAtLogin=SMAppService.mainApp.status == .enabled }
    package func bluetoothSettings() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings")!)
    }
    private func recordDiagnostic(_ line:String) {
        history.append(line)
        if history.count > 80 { history.removeFirst() }
    }
    package func exportDiagnostics() {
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
    package func diagnosticSnapshot() -> [String:Any] {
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
