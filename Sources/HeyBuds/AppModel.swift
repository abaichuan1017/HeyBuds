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
    @ObservationIgnored private let defaults:UserDefaults
    @ObservationIgnored private let services:AppServices
    private(set) var sessionID=UUID()
    var candidates:[DeviceCandidate]=[]
    /// Paired devices that look like they carry a control protocol but were
    /// filtered out by the automatic identity check, plus devices hidden by hand.
    private(set) var hiddenDevices:[DeviceCandidate]=[]
    private(set) var discovered=Discovery.Result()
    /// Manual overrides survive restarts: the automatic check is a heuristic,
    /// so the user can always add a device back or take one out.
    @ObservationIgnored private var manualIncluded:Set<String>
    @ObservationIgnored private var manualExcluded:Set<String>
    var selectedID:String? { didSet { defaults.set(selectedID,forKey:"selectedDevice") } }
    var phase="idle"
    var error:String?
    var notice:String?
    var noiseControlHint:String?
    var operationBusy=false
    let updater=NativeUpdater()
    var revision=0
    var onStatusChange:(() -> Void)?
    var onDeviceConnected:((DeviceCandidate) -> Void)?
    var onDeviceDisconnected:((DeviceCandidate) -> Void)?
    var onPreviewConnectionTip:(() -> Void)?
    var backgroundMode:Bool {
        didSet { defaults.set(backgroundMode,forKey:"backgroundMode"); onStatusChange?() }
    }
    var connectionTips:Bool {
        didSet { defaults.set(connectionTips,forKey:"connectionTips"); onStatusChange?() }
    }
    var language:String {
        didSet { defaults.set(language,forKey:"language"); revision += 1; onStatusChange?() }
    }
    var menuBattery:Bool {
        didSet { defaults.set(menuBattery,forKey:"menuBattery"); onStatusChange?() }
    }
    var autoReconnect:Bool {
        didSet { defaults.set(autoReconnect,forKey:"autoReconnect") }
    }
    var notifyLow:Bool {
        didSet { defaults.set(notifyLow,forKey:"notifyLow") }
    }
    var lowThreshold:Int {
        didSet { defaults.set(lowThreshold,forKey:"lowThreshold") }
    }
    var appearance:String {
        didSet { defaults.set(appearance,forKey:"appearance") }
    }
    var launchAtLogin=false
    @ObservationIgnored private(set) var session:DeviceSession?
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
    @ObservationIgnored private var lowAlerts=LowBatteryAlerts()
    @ObservationIgnored private var history:[String]=[]
    var interactive=false { didSet { session?.interactive=interactive } }

    init(catalog:ModelCatalog,defaults:UserDefaults = .standard,services:AppServices?=nil) {
        self.catalog=catalog;self.defaults=defaults;self.services=services ?? AppServices()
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
    var modelOverrideAllowed:Bool? { connectionFamily.map(allowsModelOverride(for:)) }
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
            guard let selectedID else { return }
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
                if self.autoReconnect, !self.manualDisconnect, !self.ready, !self.connecting, self.retryTask == nil,
                   self.candidate?.audioConnected == true, self.candidate?.systemAudioOnly == false { self.connect() }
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
            guard await self.rescan(), !Task.isCancelled, !self.sleeping, !self.manualDisconnect,
                  self.connectTask == nil, !self.ready, !self.connecting,
                  let candidate=self.candidate, candidate.audioConnected, !candidate.systemAudioOnly else { return }
            self.connect()
        }
    }
    func panelOpened() async {
        let token = connectionToken
        guard await rescan(), token == connectionToken, !stopped, !sleeping, !manualDisconnect,
              autoReconnect, connectTask == nil, !ready, !connecting,
              let candidate, candidate.audioConnected, !candidate.systemAudioOnly else { return }
        connect()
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
    /// Automatic candidates minus manual exclusions, plus manual inclusions.
    /// A selection that is no longer listed is dropped so the app never drives a
    /// device the user hid.
    private func applyDiscoveredDevices() {
        candidates=discovered.admitted.filter { !manualExcluded.contains($0.id) }
            + discovered.rejected.filter { manualIncluded.contains($0.id) }
        hiddenDevices=discovered.rejected.filter { !manualIncluded.contains($0.id) }
            + discovered.admitted.filter { manualExcluded.contains($0.id) }
        services.monitor?.watch(candidates)
        if let id=selectedID, !candidates.contains(where:{$0.id == id}) {
            if ready || connecting { disconnect(audio:false) }
            selectedID=nil
        }
        if !ready, !connecting {
            // Prefer a connected device that can actually be driven, and fall back
            // to a system-audio-only one so its connection tip still has a target.
            if candidate?.audioConnected != true,
               let next=knownConnectedDevices.first(where:{ !$0.systemAudioOnly }) ?? knownConnectedDevices.first {
                selectedID=next.id
            } else if selectedID == nil || !candidates.contains(where:{$0.id == selectedID}) {
                selectedID=candidates.first?.id
            }
        }
        updateConnectionPresence()
    }
    /// Add a filtered-out device back or hide a misdetected one, then persist it.
    func setManualVisibility(_ id:String,visible:Bool) {
        if visible { manualIncluded.insert(id); manualExcluded.remove(id) }
        else { manualExcluded.insert(id); manualIncluded.remove(id) }
        defaults.set(manualIncluded.sorted(),forKey:"manualInclude")
        defaults.set(manualExcluded.sorted(),forKey:"manualExclude")
        applyDiscoveredDevices()
        revision += 1; onStatusChange?()
    }
    var hasManualVisibility:Bool { !manualIncluded.isEmpty || !manualExcluded.isEmpty }
    func isManuallyVisible(_ id:String) -> Bool { manualIncluded.contains(id) }
    func isManuallyHidden(_ id:String) -> Bool { manualExcluded.contains(id) }
    private func updateConnectionPresence() {
        let changes=connectionPresence.update(knownConnectedDevices.map(tipDevice))
        onStatusChange?()
        guard !sleeping, !stopped else { return }
        for device in changes.removed where device.systemAudioOnly { onDeviceDisconnected?(device) }
        for device in changes.added { onDeviceConnected?(device) }
    }
    func select(_ id:String) {
        guard id != selectedID else { return }
        disconnect(audio:false); selectedID=id; manualDisconnect=false; retry=0; connect()
    }
    func connect() {
        guard !connecting, !sleeping else { return }
        guard let candidate else { error=L("先在系统蓝牙设置中配对耳机。","Pair your earbuds in Bluetooth settings first."); return }
        guard !candidate.systemAudioOnly else { return }
        guard let family=connectionFamily else { error=L("无法识别耳机控制协议。","The earbud control protocol could not be identified.");return }
        if services.hasCompetitor() { error=L("请先退出另一个耳机控制器，再连接 HeyBuds。","Quit the other earbud controller before connecting HeyBuds."); return }
        cancelRetry();connectTask?.cancel();invalidateOperation();sessionID=UUID();session?.close();session=nil
        let token=UUID(); connectionToken=token
        manualDisconnect=false; error=nil; notice=nil; noiseControlHint=nil; phase="connecting"; onStatusChange?()
        let override=overrideID
        connectTask=Task { [weak self] in
            guard let self else { return }
            defer { if self.connectionToken == token { self.connectTask=nil } }
            await self.audioCloseTask?.value
            guard !Task.isCancelled, self.connectionToken == token else { return }
            if !candidate.audioConnected, let address=candidate.classicAddress {
                await self.services.openAudio(address)
            }
            var errors:[String]=[]
            let kinds=family.transportKinds(for:candidate.protocolName)
            for kind in kinds {
                guard !Task.isCancelled, self.connectionToken == token, !self.sleeping, !self.manualDisconnect else { return }
                do {
                    let s=try self.services.makeSession(candidate,family,kind,override,self.catalog)
                    self.session=s
                    s.interactive=self.interactive
                    s.onChange = { [weak self,weak s] in
                        guard let self, self.session === s else { return }
                        self.revision += 1; self.maybeNotify(); self.updateConnectionPresence()
                    }
                    s.onClose = { [weak self,weak s] reason in
                        guard let self, self.session === s else { return }
                        self.invalidateOperation();self.sessionID=UUID()
                        self.phase="idle"; self.error=reason; self.revision += 1; self.onStatusChange?()
                        // The connection loop owns fallback while open() is in progress.
                        if self.connectTask == nil { self.scheduleReconnect() }
                    }
                    s.onDiagnostic = { [weak self] line in self?.recordDiagnostic(line) }
                    try await s.open()
                    guard !Task.isCancelled, self.connectionToken == token else { s.close(); return }
                    self.cancelRetry();self.phase="ready"; self.retry=0; self.revision += 1; self.onStatusChange?()
                    await s.initialize()
                    if self.connectionToken == token,!self.ready { self.scheduleReconnect() }
                    return
                } catch {
                    guard !Task.isCancelled, self.connectionToken == token else { return }
                    self.session?.close(); self.session=nil
                    errors.append("\(kind): \(error.localizedDescription)")
                    self.recordDiagnostic("\(kind) connection failed (\((error as NSError).code))")
                }
            }
            guard !Task.isCancelled, self.connectionToken == token else { return }
            self.phase="idle"; self.error=errors.joined(separator:"\n"); self.revision += 1; self.onStatusChange?()
            self.scheduleReconnect()
        }
    }
    private func cancelRetry() {
        retryToken=UUID();retryTask?.cancel();retryTask=nil
    }
    private func scheduleReconnect() {
        guard autoReconnect,!manualDisconnect,!sleeping,!ready,retryTask == nil,candidate?.systemAudioOnly != true else { return }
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
            guard scanned,self.autoReconnect,!self.sleeping,!self.manualDisconnect,!self.ready,!self.connecting,
                  self.connectionToken == connection else { return }
            // Discovery may select a different connected device. It gets a new attempt.
            if self.selectedID != device { self.retry=0 }
            if self.candidate?.audioConnected == true { self.connect() }
        }
    }
    private func invalidateOperation() {
        operationToken=UUID();operationTask?.cancel();operationTask=nil;operationBusy=false
    }
    func disconnect(audio:Bool=true) {
        manualDisconnect=true;cancelRetry();connectTask?.cancel();connectTask=nil
        connectionToken=UUID()
        invalidateOperation();sessionID=UUID()
        session?.close(); session=nil; phase="idle"; revision += 1; notice=nil; noiseControlHint=nil; onStatusChange?()
        if audio, let address=candidate?.classicAddress {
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
    func perform(noiseControl:Bool=false,_ operation:@escaping (DeviceSession) async throws -> WriteOutcome) {
        guard !operationBusy, ready, let session else { return }
        let token=UUID();operationToken=token
        operationBusy=true; error=nil; notice=nil; noiseControlHint=nil
        operationTask=Task { [weak self,weak session] in
            guard let self else { return }
            defer { if self.operationToken == token { self.operationBusy=false;self.operationTask=nil } }
            guard let session,!Task.isCancelled,self.operationToken == token,self.session === session else { return }
            do {
                let result=try await operation(session)
                guard self.session === session,self.operationToken == token,!Task.isCancelled else { return }
                let feedback=result == .confirmed ? L("已从耳机确认","Confirmed by earbuds") : L("请求已发送，设备未提供状态回读","Request sent; device provides no readback")
                if noiseControl {
                    // The confirmed selection already conveys success. Keep any ACK-only
                    // feedback in the reserved noise caption instead of resizing the footer.
                    self.noiseControlHint=result == .confirmed ? nil : feedback
                } else { self.notice=feedback }
            } catch is CancellationError { }
            catch {
                guard self.session === session,self.operationToken == token,!Task.isCancelled else { return }
                if noiseControl, let hint=self.noiseWearHint(for:error) {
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
    func performRefresh() {
        guard let session, ready, !operationBusy else { return }
        let token=UUID();operationToken=token;operationBusy=true
        operationTask=Task { [weak self] in
            guard let self else { return }
            defer { if self.operationToken == token { self.operationBusy=false;self.operationTask=nil } }
            guard !Task.isCancelled,self.operationToken == token,self.session === session else { return }
            await session.refresh()
        }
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
    private func maybeNotify() {
        guard ready,notifyLow,let device=selectedID else { return }
        for (slot,value) in state.batteries {
            guard let identifier=lowAlerts.notificationID(device:device,slot:slot,reading:value,threshold:lowThreshold) else { continue }
            let content=UNMutableNotificationContent()
            content.title="HeyBuds"
            let part=model?.singleBattery == true ? L("耳机","Headphones") : slot == .left ? L("左耳","Left earbud") : slot == .right ? L("右耳","Right earbud") : L("充电盒","Case")
            content.body="\(part) · \(value.percent)%"; content.sound = .default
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
