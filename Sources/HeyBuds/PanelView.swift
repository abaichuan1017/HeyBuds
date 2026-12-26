import HeyBudsKit
import SwiftUI
import AppKit
import HeyBudsProtocol
import HeyBudsBluetooth

struct PanelNavigation {
    enum Page: Hashable { case home,hosts,device,advanced,settings,health }
    private var path: [Page] = []
    var page: Page { path.last ?? .home }
    private(set) var goingBack = false

    mutating func open(_ destination: Page) {
        guard destination != page else { return }
        goingBack = destination == .home
        if goingBack { path.removeAll() }
        else { path.append(destination) }
    }
    mutating func back() {
        goingBack = true
        _ = path.popLast()
    }
}

struct PanelView: View {
    @Bindable var app:AppModel
    var onHeightChange:((CGFloat) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    // A type alias selects the native State property wrapper rather than SDK 27 macros.
    @ViewState private var navigation = PanelNavigation()
    private var page: PanelNavigation.Page { navigation.page }
    @ViewState<CGFloat> private var contentHeight=300
    @ViewState<EQEditingContext?> private var editEQ:EQEditingContext? = nil
    @ViewState private var findSession:UUID?
    @ViewState private var manualDevices=false
    private var maxHeight:CGFloat { max(280,(NSScreen.main?.visibleFrame.height ?? 800)-100) }
    var body:some View {
        let offset: CGFloat = reduceMotion ? 0 : (navigation.goingBack ? -8 : 8)
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                if page == .home { header; home }
                else { navigationHeader; pageContent }
                messages
                footer
            }
            .padding(16)
            .frame(maxWidth:.infinity,alignment:.leading)
            .fixedSize(horizontal:false,vertical:true)
            .onGeometryChange(for:CGFloat.self) { geometry in geometry.size.height } action: { height in
                guard height.isFinite, height > 0 else { return }
                let measured=ceil(height)
                guard abs(contentHeight-measured) > 0.5 else { return }
                var transaction=Transaction(animation:nil)
                transaction.disablesAnimations=true
                withTransaction(transaction) {
                    contentHeight=measured
                    onHeightChange?(min(measured,maxHeight))
                }
            }
        }
        .id(page)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
        .frame(width:360,height:min(contentHeight,maxHeight))
        // Move only the incoming content. Fading native switches during insertion makes them flash.
        .keyframeAnimator(initialValue:CGFloat.zero,trigger:reduceMotion ? .home : page) { content, x in
            content.offset(x:x)
        } keyframes: { _ in
            MoveKeyframe(offset)
            CubicKeyframe(0.0,duration:0.18)
        }
        .background(reduceTransparency ? Color(nsColor:.windowBackgroundColor) : Color.clear)
        .preferredColorScheme(app.appearance == "dark" ? .dark : app.appearance == "light" ? .light : nil)
        .sheet(isPresented:$manualDevices) { ManualDeviceSheet(app:app) }
        .sheet(item:$editEQ) { context in EQEditor(app:app,context:context) { if editEQ?.id == context.id { editEQ=nil } } }
        .alert(L("查找耳机","Find earbuds"),isPresented:Binding(
            get:{ findSession != nil },set:{ if !$0 { findSession=nil } }),presenting:findSession) { sessionID in
            Button(L("开始响铃","Start ringing")) {
                guard app.sessionID == sessionID, canFind else { return }
                app.perform { try await $0.find(true) }
            }
            Button(L("取消","Cancel"),role:.cancel) { }
        } message: { _ in Text(L("请先摘下耳机。可随时点“停止响铃”结束。","Remove the earbuds first. Use Stop ringing to end the sound.")) }
        .font(.system(size:13))
        .onChange(of:app.selectedID) { _,_ in navigation.open(.home);editEQ=nil;findSession=nil }
        .onChange(of:app.sessionID) { _,_ in editEQ=nil;findSession=nil }
    }
    private var header:some View {
        HStack(spacing:10) {
            Image(systemName:app.model?.singleBattery == true || app.candidate?.systemAudioOnly == true ? "headphones" : EarbudIcon.pair)
                .font(.system(size:24)).foregroundStyle(.primary).accessibilityHidden(true)
                .frame(width:36,height:40)
            DeviceMenu(title:app.candidate == nil ? L("未连接","Not connected") : app.title) {
                ForEach(app.candidates) { candidate in
                    Button { app.select(candidate.id) } label: {
                        if app.selectedID == candidate.id { Label(candidate.name,systemImage:"checkmark") }
                        else { Text(candidate.name) }
                    }
                }
                if !app.candidates.isEmpty { Divider() }
                Button(L("重新查找设备","Refresh devices")) { Task { await app.rescan() } }
                Button(L("管理设备…","Manage devices…")) { manualDevices=true }
                Button(L("蓝牙设置…","Bluetooth Settings…")) { app.bluetoothSettings() }
            }
            .accessibilityLabel(L("选择设备","Select device"))
            .accessibilityValue((app.bluetoothConnected ? L("已连接 · ","Connected · ") : L("未连接 · ","Not connected · "))+app.title)
            .help(L("选择已配对的耳机","Select paired earbuds"))
            Spacer(minLength:0)
            ZStack {
                if app.connecting || app.operation == .write {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(app.connecting ? app.status : L("正在更新","Updating"))
                }
            }.frame(width:16,height:16)
            bluetoothButton
        }
    }
    private var bluetoothButton:some View {
        let connected = app.bluetoothConnected
        let state = connected ? L("蓝牙已连接","Bluetooth connected") : L("蓝牙未连接","Bluetooth disconnected")
        let action: () -> Void
        let actionLabel: String
        if app.candidate == nil || (app.candidate.map(app.supportsConnection) == false && app.localSession == nil) {
            action = app.bluetoothSettings
            actionLabel = L("打开系统蓝牙设置","Open Bluetooth Settings")
        } else if app.connecting {
            action = { app.disconnect(audio:false) }
            actionLabel = L("取消连接","Cancel connection")
        } else if app.ready {
            action = { app.disconnect(audio:true) }
            actionLabel = L("断开耳机","Disconnect earbuds")
        } else {
            action = app.connect
            actionLabel = connected ? L("连接耳机控制通道","Connect earbud controls") : L("连接耳机","Connect earbuds")
        }
        return BluetoothStatusButton(connected:connected,actionLabel:actionLabel,state:state,action:action).disabled(app.pausedForSetup)
    }
    static func readOnlyNoise(model:DeviceModel?, state:DeviceState, local:Bool) -> NoiseMode? {
        guard !local, model?.noiseOptions.isEmpty == true, state.observedQueries.contains(Command.noise)
        else { return nil }
        return state.noise
    }

    @ViewBuilder private var home:some View {
        if app.pausedForSetup {
            Label(app.status, systemImage: "headphones").card()
        } else if let device=app.candidate, app.usesSystemAudioControls(device), !app.ready {
            systemBattery(device)
            VStack(alignment:.leading,spacing:12) {
                Text(app.status).font(.system(size:14,weight:.semibold))
                if device.audioConnected { OutputVolumeView(route:device.audioRoute,service:app.volume) }
            }.card()
        } else if app.ready {
            if let device=app.candidate, device.audioConnected, app.unlisted(device) || app.usesSystemAudioControls(device) {
                OutputVolumeView(route:device.audioRoute,service:app.volume).card()
            }
            if app.showsBattery {
                BatteryRow(display:app.batteryDisplay,threshold:app.lowThreshold).padding(.vertical,6)
            } else if let device = app.candidate, app.localSession != nil {
                systemBattery(device)
            }
            if app.model?.noiseOptions.isEmpty == false { noiseCard }
            else if let current = Self.readOnlyNoise(model:app.model, state:app.state, local:app.localSession != nil) {
                LabeledContent(L("聆听模式（只读）","Listening mode (read-only)"), value:noiseLabel(current)).card()
            }
            if let device = app.candidate, device.audioConnected, app.unlisted(device), let local = app.localSession {
                let rows = LocalStatusRows(app: app, session: local)
                let mute = availableFeature("outputMute")
                if !rows.values.isEmpty || mute != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        rows.font(.callout)
                        if let mute {
                            featureToggle(mute, title: featureLabel(mute.key), detail: nil, symbol: "speaker.slash")
                        }
                    }.card()
                }
            }
            if app.model?.family == .earfun, let dual = app.state.switches[0x11] {
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent(L("双设备连接", "Dual connection"), value: dual ? L("开启","On") : L("关闭","Off"))
                    Text(L("更改此项会重启耳机，请使用官方 App。","Changing this restarts the earbuds. Use the official app."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.card()
            }
            if app.session?.canQuery(Command.hosts) == true || app.features.contains(where:{$0.key == "dual"}) {
                navRow(L("多设备连接","Connected devices"),symbol:"laptopcomputer.and.iphone",target:.hosts)
            }
            if app.localSession == nil || hasSoundControls || hasGameControls || hasEarbudControls ||
                availableFeature("longBattery") != nil {
                navRow(L("高级功能","Advanced features"),symbol:"slider.horizontal.3",target:.advanced)
            }
        } else {
            VStack(alignment:.leading,spacing:10) {
                if app.candidate == nil, !app.hiddenDevices.isEmpty {
                    Text(L("没有可显示的耳机","No visible headphones")).foregroundStyle(.secondary)
                    HStack {
                        Button(L("管理设备…","Manage devices…")) { manualDevices=true }.buttonStyle(.glassProminent)
                        Button(L("蓝牙设置…","Bluetooth Settings…"),action:app.bluetoothSettings)
                    }
                } else if app.candidate == nil {
                    Text(L("请先在蓝牙设置中配对耳机。","Pair your headphones in Bluetooth Settings."))
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Button(L("打开蓝牙设置…","Open Bluetooth Settings…"),action:app.bluetoothSettings)
                        .buttonStyle(.glassProminent)
                } else {
                    Text(app.status).font(.system(size:14,weight:.semibold))
                    HStack {
                        Button(L("蓝牙设置…","Bluetooth Settings…"),action:app.bluetoothSettings)
                        Spacer()
                        if app.connecting {
                            Button(L("取消","Cancel")) { app.disconnect(audio:false) }.buttonStyle(.glass)
                        } else if app.controlReconnectRequired, app.bluetoothConnected {
                            Button(L("重试控制连接","Retry controls"),action:app.connect)
                                .buttonStyle(.glassProminent)
                        } else {
                            Button(app.bluetoothConnected ? L("连接控制通道","Enable controls") : L("连接","Connect"),
                                   action:app.connect).buttonStyle(.glassProminent)
                        }
                    }
                }
            }.card()
        }
        if app.health.enabled, !app.pausedForSetup, app.candidate != nil {
            navRow(L("健康","Health"),symbol:"heart",target:.health)
        }
    }
    @ViewBuilder private func systemBattery(_ device: DeviceCandidate) -> some View {
        if app.interactive, device.systemAudioOnly, device.audioConnected, device.visibility != .nonAudio,
           let address = device.classicAddress, let profile = app.batteryProfile(for: device) {
            SystemBatteryRow(address: address, profile: profile, threshold: app.lowThreshold).id(device.id)
        }
    }
    @ViewBuilder private var noiseCard:some View {
        if app.model?.family == .edifier {
            VStack(spacing:10) {
                noiseModeButtons
                if app.state.noise == .transparency, let level = app.state.edifierAmbient {
                    settingPicker(L("环境声音量","Ambient level"),selection:Binding(get:{level},set:{ value in
                        app.perform { try await $0.setEdifierAmbient(value) }
                    }),choices:(-3...3).map { .init($0,String($0)) })
                }
                if app.model?.isW830 == true, let slot = app.state.edifierSlot, slot <= 4 {
                    settingPicker(L("降噪模式","ANC mode"),selection:Binding(get:{slot},set:{ value in
                        app.perform { try await $0.setEdifierSlot(value) }
                    }),choices:[.init(1,L("深度","Deep")),.init(2,L("舒适","Comfort")),
                                .init(3,L("宽频","Broadband")),.init(4,L("防风","Wind reduction"))])
                }
            }.card().disabled(!app.canWrite(Command.setNoise,reading:Command.noise))
        } else if app.model?.family == .sony {
            VStack(spacing:10) {
                noiseModeButtons
                if let noise=app.state.sonyNoise,noise.mode == .transparency,let profile=SonyProtocol.profile(model:app.model),profile.supportsFocusOnVoice || noise.ambientLevel != nil {
                    Divider()
                    if let level=noise.ambientLevel,SonyProtocol.profile(model:app.model)?.supportsAmbientLevel == true {
                        settingPicker(L("通透强度","Ambient level"),selection:Binding(get:{level},set:{ value in
                            app.perform { try await $0.setSonyAmbient(level:value,focusOnVoice:noise.focusOnVoice) }
                        }),choices:(1...20).map { .init($0,String($0)) })
                    }
                    if profile.supportsFocusOnVoice {
                        settingToggle(L("语音聚焦","Focus on voice"),isOn:Binding(get:{noise.focusOnVoice},set:{ voice in
                            app.perform { try await $0.setSonyFocusOnVoice(voice) }
                        }))
                    }
                }
            }.card().disabled(!app.canWrite(Command.setNoise,reading:Command.noise))
                .accessibilityElement(children:.contain).accessibilityLabel(L("降噪控制","Noise control"))
        } else if app.model?.family == .bose {
            VStack(spacing:10) {
                noiseModeButtons
                if let cnc=app.session?.boseCNC,cnc.maximum <= 10,app.session?.canSetBoseCNC == true {
                    Divider()
                    settingPicker(L("环境声音","Ambient sound"),helpText:L("0 为最大降噪，数值越大环境声音越多。","0 is maximum cancellation; higher values admit more ambient sound."),selection:Binding(get:{cnc.level},set:{ level in
                        app.perform { try await $0.setBoseCNC(level) }
                    }),choices:(0...cnc.maximum).map { .init($0,String($0)) })
                }
            }.card().disabled(app.operationBusy)
        } else if app.model?.family == .samsung {
            // Only the mode buttons depend on the noise byte. Levels and
            // touch controls are reported independently in the same packet.
            VStack(spacing:10) {
                noiseModeButtons
                if let controls=app.state.samsungControls {
                    if let level=controls.ambientLevel {
                        Divider()
                        settingPicker(L("环境音量","Ambient volume"),selection:Binding(get:{level},set:{ value in
                            app.perform { try await $0.setSamsungAmbientLevel(value) }
                        }),choices:(0...4).map { .init($0,String($0+1)) })
                    }
                    if let level=controls.ancLevel {
                        Divider()
                        settingPicker(L("降噪强度","ANC strength"),selection:Binding(get:{level},set:{ value in
                            app.perform { try await $0.setSamsungANCLevel(value) }
                        }),choices:(0...4).map { .init($0,String($0+1)) })
                    }
                    if app.model?.id == "samsung:buds2" || app.model?.id == "samsung:buds2-pro" {
                        Divider()
                        settingToggle(L("锁定触控","Lock touch controls"),isOn:Binding(get:{controls.touchLocked},set:{ locked in
                            app.perform { try await $0.setSamsungTouchLocked(locked) }
                        }))
                    }
                }
            }.card().disabled(!app.ready || app.operationBusy)
        } else {
            noiseModeButtons.card().accessibilityElement(children:.contain)
                .accessibilityLabel(L("降噪控制","Noise control"))
        }
    }
    private var noiseModeButtons:some View {
        NoiseControls(options:app.model?.noiseOptions ?? [],selection:app.state.noise,pending:app.pendingNoise,
                      enabled:app.canWrite(Command.setNoise,reading:app.model?.isT500 == true ? nil : Command.noise),
                      select:app.selectNoise)
    }
    private var footerHintText:String? {
        if page == .home {
            if let hint=app.noiseControlHint { return hint }
            if let target=app.pendingNoise {
                let label=noiseLabel(target) + (target.group == .anc && target != .anc ? L("降噪"," ANC") : "")
                return L("正在切换至","Switching to ") + label + "…"
            }
            if app.ready, app.model?.noiseOptions.isEmpty == false, app.state.noise == nil {
                return L("等待耳机报告当前模式","Waiting for the current mode")
            }
        }
        return app.notice
    }
    @ViewBuilder private var eqPicker:some View {
        if app.model?.presets.isEmpty == false || !app.state.customEQ.isEmpty {
            HStack(spacing:9) {
                Image(systemName:"music.note.list").frame(width:18).foregroundStyle(.secondary)
                Text(L("均衡器","Equalizer")).fixedSize()
                Spacer(minLength:12)
                Menu {
                    ForEach(app.presets) { p in eqChoice(p.id,name:app.language == "en" ? p.english : p.chinese) }
                    if !app.presets.isEmpty, !app.state.customEQ.isEmpty { Divider() }
                    ForEach(app.state.customEQ) { p in eqChoice(p.id,name:EQEditingContext.displayName(p,family:app.model?.family)) }
                } label: {
                    HStack(spacing:6) {
                        Text(selectedEQName).lineLimit(1).truncationMode(.tail)
                        Image(systemName:"chevron.up.chevron.down").font(.system(size:9,weight:.semibold))
                    }.foregroundStyle(.secondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .frame(maxWidth:148,alignment:.trailing).fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel(L("均衡器","Equalizer"))
                    .accessibilityValue(selectedEQName)
                    .disabled(!app.canWrite(Command.setEQ,reading:Command.equalizer))
            }.padding(.vertical,6).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var selectedEQName:String {
        guard let id=app.state.eq else { return L("未知","Unknown") }
        if let preset=app.presets.first(where:{$0.id == id}) { return app.language == "en" ? preset.english : preset.chinese }
        if let preset=app.state.customEQ.first(where:{$0.id == id}) { return EQEditingContext.displayName(preset,family:app.model?.family) }
        if app.model?.family == .google && id == 255 { return L("自定义","Custom") }
        return L("预设 ","Preset ")+String(id)
    }
    private func eqChoice(_ id:UInt8,name:String) -> some View {
        Button {
            guard app.state.eq != id || (app.model?.gameBlocksEQ == true && (app.state.gameSound ?? 0) > 0) else { return }
            app.perform { try await $0.setEQ(id) }
        } label: {
            if app.state.eq == id { Label(name,systemImage:"checkmark") }
            else { Text(name) }
        }
    }
    private var spatialControls:some View {
        VStack(alignment:.leading,spacing:9) {
            Text(app.model?.isW830 == true ? L("场景模式","Scene mode") : L("空间音频","Spatial audio")).fontWeight(.semibold)
            ForEach(app.model?.spatialModes ?? [],id:\.self) { mode in
                Button {
                    guard app.state.spatial != mode || (mode > 0 && app.model?.gameBlocksSpatial == true && (app.state.gameSound ?? 0) > 0) else { return }
                    app.perform { try await $0.setSpatial(mode) }
                } label: {
                    HStack(spacing:10) {
                        Image(systemName:mode == 0 ? "headphones" : mode == 1 ? "hifispeaker.2" : "person.fill.viewfinder")
                            .frame(width:22)
                        if app.model?.isW830 == true {
                            Text(mode == 0 ? L("音乐","Music") : mode == 1 ? L("游戏","Game") : L("空间音效","Spatial sound"))
                        } else { Text(spatialLabel(mode)) }
                        Spacer()
                        if app.state.spatial == mode { Image(systemName:"checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                    }.padding(.vertical,4).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!app.canWrite(Command.setSpatial,reading:Command.spatial))
            }
        }.padding(.vertical,6)
    }
    private var navigationHeader:some View {
        PanelNavigationHeader(title:pageTitle) { navigation.back() }
    }
    private var pageTitle:String {
        switch page {
        case .home:return "HeyBuds"
        case .hosts:return L("多设备连接","Connected devices")
        case .device:return L("设备信息","Device info")
        case .advanced:return L("高级功能","Advanced features")
        case .settings:return L("设置","Settings")
        case .health:return L("健康","Health")
        }
    }
    @ViewBuilder private var pageContent:some View {
        switch page {
        case .hosts: hostsPage
        case .device: devicePage
        case .advanced: advancedPage
        case .settings: settingsPage
        case .health: HealthPage(app: app)
        case .home: EmptyView()
        }
    }
    private var canAdjustEQ:Bool {
        (!app.presets.isEmpty || !app.state.customEQ.isEmpty) && app.session?.canWrite(Command.setEQ,reading:Command.equalizer) == true
    }
    private var canCustomizeEQ:Bool {
        app.model?.customEQFrequencies.isEmpty == false && app.session?.canWrite(Command.setCustomEQ,reading:Command.customEQ) == true
    }
    private var canAdjustBass:Bool { app.state.bass != nil && app.session?.canWrite(Command.setBass,reading:Command.bass) == true }
    private var canAdjustSpatial:Bool { app.supportsSpatialAudio && app.session?.canWrite(Command.setSpatial,reading:Command.spatial) == true }
    private var canAdjustGameSound:Bool {
        app.model?.gameTypes.isEmpty == false && app.state.gameSound != nil && app.session?.canWrite(Command.setGameSound,reading:Command.gameSound) == true
    }
    private var gameFeature:FeatureDefinition? {
        guard let feature=app.session?.gameFeature, app.session?.canSetFeature(feature) == true else { return nil }
        return feature
    }
    private func availableFeature(_ key:String) -> FeatureDefinition? {
        app.features.first { $0.key == key && app.session?.canSetFeature($0) == true }
    }
    private var configurableGestures:[GestureEntry] {
        guard app.session?.canWrite(Command.setGestures,reading:Command.gestures) == true else { return [] }
        return app.state.gestures.filter { $0.mode == 1 && (app.session?.gestureActions($0).count ?? 0) > 1 }
    }
    private var canFind:Bool { app.model?.function["findDevice"].enabled == true && app.session?.canWrite(Command.find) == true }
    private var hasSoundControls:Bool {
        app.state.promptVolume != nil || canAdjustEQ || canCustomizeEQ || canAdjustBass || canAdjustSpatial || availableFeature("spatialSound") != nil || availableFeature("voice") != nil
    }
    private var hasGameControls:Bool { gameFeature != nil || canAdjustGameSound }
    private var canStopFinding:Bool { app.session?.canStopFinding == true }
    private var hasEarbudControls:Bool { availableFeature("wear") != nil || availableFeature("autoAnswer") != nil || !configurableGestures.isEmpty || canFind || canStopFinding }
    private var assistanceFeatures:[FeatureDefinition] { ["hearing","hearingProtection","wind"].compactMap(availableFeature) }
    @ViewBuilder private var soundControls:some View {
        if let volume = app.state.promptVolume {
            settingPicker(L("耳机提示音量", "Prompt volume"), isDisabled: app.operationBusy,
                          selection: Binding(get: { volume }, set: { level in
                app.perform { try await $0.setPromptVolume(level) }
            }), choices: [.init(6, L("低", "Low")), .init(10, L("中", "Medium")), .init(12, L("高", "High"))])
            if availableFeature("spatialSound") != nil { Divider() }
        }
        if canAdjustEQ { eqPicker }
        if canCustomizeEQ {
            if canAdjustEQ { Divider() }
            VStack(alignment:.leading,spacing:8) {
                ForEach(app.state.customEQ) { entry in
                    HStack {
                        Text(EQEditingContext.displayName(entry,family:app.model?.family)).lineLimit(1); Spacer()
                        Button(L("编辑","Edit")) { editEQ=EQEditingContext(app:app,entry:entry) }.disabled(app.operationBusy)
                    }
                }
                if let model=app.model, EQEditingContext.supportsNaming(model.family),
                   app.state.customEQ.count < model.customEQMax {
                    Button {
                        let frequencies=model.customEQFrequencies
                        let entry=CustomEQEntry(name:"HeyBuds",minimum:model.customEQMinimum,maximum:model.customEQMaximum,
                                                frequencies:frequencies,gains:Array(repeating:0,count:frequencies.count))
                        editEQ=EQEditingContext(app:app,entry:entry)
                    } label: {
                        Label(L("新建自定义 EQ","Create custom EQ"),systemImage:"plus")
                    }.disabled(app.operationBusy)
                }
            }.padding(.vertical,8)
        }
        if canAdjustBass, let bass=app.state.bass {
            if canAdjustEQ || canCustomizeEQ { Divider() }
            BassSlider(app:app,state:bass).padding(.vertical,8)
        }
        if canAdjustSpatial || availableFeature("spatialSound") != nil {
            if canAdjustEQ || canCustomizeEQ || canAdjustBass { Divider() }
            if canAdjustSpatial { spatialControls }
            else if let feature=availableFeature("spatialSound") {
                featureToggle(feature,title:L("空间音效","Spatial sound"),detail:nil,symbol:"waveform.path")
            }
        }
        if let voice=availableFeature("voice") {
            if canAdjustEQ || canCustomizeEQ || canAdjustBass || canAdjustSpatial || availableFeature("spatialSound") != nil { Divider() }
            featureToggle(voice,title:featureLabel(voice.key),detail:nil,symbol:"person.wave.2")
        }
    }
    @ViewBuilder private var gameControls:some View {
        if let game=gameFeature {
            featureToggle(game,title:L("游戏模式","Game mode"),detail:nil,symbol:"gamecontroller")
        }
        if canAdjustGameSound {
            if gameFeature != nil { Divider() }
            HStack(spacing:9) {
                Image(systemName:"waveform").frame(width:18).foregroundStyle(.secondary)
                Text(L("游戏音效","Game sound"))
                Spacer(minLength:12)
                Picker(L("游戏音效","Game sound"),selection:Binding(get:{app.state.gameSound.map(Int.init) ?? -1},set:{ value in
                    if let mode=UInt8(exactly:value) { app.perform { try await $0.setGameSound(mode) } }
                })) {
                    Text(L("关闭","Off")).tag(0)
                    ForEach(app.model?.gameTypes ?? [],id:\.self) { Text(L("音效 ","Effect ")+String($0)).tag(Int($0)) }
                }.labelsHidden().fixedSize().disabled(app.operationBusy)
            }.padding(.vertical,6).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    @ViewBuilder private var earbudControls:some View {
        if let wear=availableFeature("wear") {
            featureToggle(wear,title:L("佩戴检测","In-ear detection"),detail:nil,symbol:"ear")
        }
        if let auto=availableFeature("autoAnswer") {
            if availableFeature("wear") != nil { Divider() }
            featureToggle(auto,title:featureLabel(auto.key),detail:nil,symbol:"phone")
        }
        ForEach(configurableGestures) { entry in
            if availableFeature("wear") != nil || availableFeature("autoAnswer") != nil || entry.id != configurableGestures.first?.id { Divider() }
            HStack(spacing:10) {
                Text((entry.side == 1 ? L("左耳 · ","Left · ") : L("右耳 · ","Right · "))+gestureLabel(entry.gesture))
                Spacer(minLength:8)
                Picker(L("操作","Action"),selection:Binding(get:{entry.action},set:{ value in app.perform { try await $0.setGesture(entry,action:value) } })) {
                    ForEach(Array(Set((app.session?.gestureActions(entry) ?? [])+[entry.action])).sorted(),id:\.self) { Text(actionLabel($0,family:app.model?.family)).tag($0) }
                }.labelsHidden().frame(maxWidth:138).disabled(app.operationBusy)
                    .accessibilityLabel((entry.side == 1 ? L("左耳 · ","Left · ") : L("右耳 · ","Right · "))+gestureLabel(entry.gesture))
            }.padding(.vertical,6)
        }
        if canFind || canStopFinding {
            if availableFeature("wear") != nil || availableFeature("autoAnswer") != nil || !configurableGestures.isEmpty { Divider() }
            HStack {
                Button(L("查找耳机","Find earbuds")) { findSession=app.sessionID }.disabled(!canFind)
                Spacer()
                Button(L("停止响铃","Stop ringing")) { app.perform { try await $0.find(false) } }.disabled(!canStopFinding)
            }.padding(.vertical,8).disabled(app.operationBusy)
        }
    }
    private var hostsPage:some View {
        VStack(alignment:.leading,spacing:12) {
            if !app.ready { offlineNote }
            if let feature=app.features.first(where:{$0.key == "dual"}) { featureToggle(feature,title:L("双设备连接","Dual connection"),detail:L("同时连接两台设备","Connect to two hosts")).card() }
            ForEach(app.state.hosts) { host in
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Image(systemName:host.current ? "laptopcomputer" : "laptopcomputer.and.iphone")
                        Text(host.name.isEmpty ? L("未命名设备","Unnamed device") : host.name).fontWeight(.medium)
                        Spacer()
                        if host.current { Text(L("当前","Current")).font(.caption).foregroundStyle(.secondary) }
                    }
                    HStack {
                        Text(host.connected ? L("已连接","Connected") : host.connection == 1 ? L("已配对","Paired") : host.connection == 0 ? L("未连接","Disconnected") : L("状态未知","Unknown status"))
                            .font(.caption).foregroundStyle(.secondary)
                        if host.audioActive { Label(L("播放中","Playing"),systemImage:"waveform").font(.caption).foregroundStyle(.secondary) }
                        if host.preferred || (app.state.automaticPriority == false && app.state.priorityAddress == host.address) {
                            Text(L("优先设备","Priority device")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !host.current {
                            Button(host.connected ? L("断开","Disconnect") : L("连接","Connect")) { app.perform { try await $0.operateHost(host.connected ? .disconnect : .connect,host:host) } }
                                .disabled(app.operationBusy || app.session?.canOperateHost(host.connected ? .disconnect : .connect,host:host) != true)
                                .help(L("连接或断开所选设备。","Connect or disconnect the selected host."))
                        }
                    }
                }.card()
            }
            if app.state.hosts.isEmpty { Text(L("耳机尚未报告连接设备列表。","No connected-host list has been reported.")).foregroundStyle(.secondary) }
            if app.model?.hostOperationAvailable("setPriorityDevice",firmware:app.state.firmwareRevision) == true {
                settingsGroup(L("连接策略","Connection strategy")) {
                    if app.session?.canQuery(Command.priority) == true || app.state.observedQueries.contains(Command.hosts) && app.model?.family == .huawei {
                        HStack {
                            Text(L("优先连接","Preferred host")); Spacer()
                            Picker(L("优先连接","Preferred host"),selection:Binding(get:{prioritySelection},set:{ selection in
                                if selection == "auto" { app.perform { try await $0.operateHost(.automatic) } }
                                else if let host=app.state.hosts.first(where:{$0.id == selection}) {
                                    app.perform { try await $0.operateHost(.priority,host:host) }
                                }
                            })) {
                                if prioritySelection == "unknown" { Text(L("尚未上报","Not reported")).tag("unknown") }
                                if app.session?.canOperateHost(.automatic) == true { Text(L("自动选择","Automatic")).tag("auto") }
                                ForEach(app.state.hosts.filter(\.connected)) { host in
                                    Text(host.name.isEmpty ? L("未命名设备","Unnamed device") : host.name).tag(host.id)
                                }
                            }.labelsHidden().frame(maxWidth:156)
                                .disabled(app.operationBusy || (app.session?.canOperateHost(.automatic) != true && !app.state.hosts.contains { app.session?.canOperateHost(.priority,host:$0) == true }))
                        }.padding(.vertical,6)
                    } else {
                        Text(L("此耳机当前未开放连接优先级设置。","Connection priority is not currently available from these earbuds."))
                            .font(.system(size:11)).foregroundStyle(.secondary).padding(.vertical,6)
                    }
                }
            }
        }
    }
    private var prioritySelection:String {
        if app.state.automaticPriority == true { return "auto" }
        if app.state.automaticPriority != true,
           let host=app.state.hosts.first(where:{$0.connected && $0.address == app.state.priorityAddress}) { return host.id }
        return "unknown"
    }
    private var devicePage:some View {
        VStack(alignment:.leading,spacing:12) {
            if !app.ready { offlineNote }
            VStack(spacing:10) {
                infoRow(L("型号","Model"),app.model?.name ?? L("未知","Unknown"))
                infoRow(L("产品 ID","Product ID"),app.state.productID ?? "—")
                infoRow(L("固件","Firmware"),app.state.firmware ?? "—")
                infoRow(L("编解码器","Codec"),app.state.codec ?? "—")
                infoRow(L("控制连接","Control transport"),app.transportLabel.isEmpty ? "—" : app.transportLabel)
            }.card()
        }
    }
    private var advancedPage:some View {
        VStack(alignment:.leading,spacing:16) {
            if !app.ready { offlineNote }
            if hasSoundControls {
                settingsGroup(L("声音与音效","Sound & audio")) { soundControls }
            }
            if hasGameControls {
                settingsGroup(L("游戏","Gaming")) { gameControls }
            }
            if hasEarbudControls {
                settingsGroup(L("佩戴与操作","Wearing & controls")) { earbudControls }
            }
            if !assistanceFeatures.isEmpty {
                settingsGroup(L("辅助与健康","Assistance & health")) {
                    ForEach(assistanceFeatures) { feature in
                        if feature.id != assistanceFeatures.first?.id { Divider() }
                        featureToggle(feature,title:featureLabel(feature.key),detail:nil)
                    }
                }
            }
            if let feature=availableFeature("longBattery") {
                settingsGroup(L("电源","Power")) {
                    featureToggle(feature,title:featureLabel(feature.key),detail:nil)
                }
            }
            if app.ready, !hasSoundControls, !hasGameControls, !hasEarbudControls, assistanceFeatures.isEmpty, availableFeature("longBattery") == nil {
                Text(L("耳机尚未报告其他可用功能。","No additional features have been reported by the earbuds."))
                    .foregroundStyle(.secondary)
            }
        }
    }
    private var settingsPage:some View {
        VStack(alignment:.leading,spacing:12) {
            settingsGroup(L("常规","General")) {
                settingPicker(L("语言","Language"),selection:Binding(get:{app.language == "en" ? "en" : "zh"},set:{app.language=$0}),choices:[
                    .init("zh","简体中文"),.init("en","English")
                ])
                Divider()
                settingPicker(L("外观","Appearance"),selection:Binding(get:{["light","dark"].contains(app.appearance) ? app.appearance : "system"},set:{app.appearance=$0}),choices:[
                    .init("system",L("跟随系统","System")),.init("light",L("浅色","Light")),.init("dark",L("深色","Dark"))
                ])
                Divider()
                settingToggle(L("菜单栏显示电量","Battery in menu bar"),isOn:$app.menuBattery)
                Divider()
                settingToggle(L("断线自动重连","Reconnect automatically"),isOn:$app.autoReconnect)
                Divider()
                settingToggle(L("后台运行","Background mode"),helpText:L("没有蓝牙音频设备连接时隐藏图标，重新打开 HeyBuds 可进入设置。","Hide the icon when no Bluetooth audio device is connected. Reopen HeyBuds to access settings."),isOn:$app.backgroundMode)
                Divider()
                settingToggle(L("登录时启动","Launch at login"),isOn:Binding(get:{app.launchAtLogin},set:app.setLogin))
            }.onAppear { app.refreshLoginStatus() }
            settingsGroup(L("提醒","Notifications")) {
                settingToggle(L("连接提示","Connection pop-up"),helpText:L("耳机连接时提醒。仅使用系统音频的设备断开时也会提醒。","Show a pop-up on connection, and also on disconnection for devices using system audio controls."),isOn:$app.connectionTips)
                Divider()
                settingAction(L("预览连接提示","Preview connection pop-up"),symbol:"play.circle") { app.onPreviewConnectionTip?() }
                Divider()
                settingToggle(L("低电量提醒","Low battery notifications"),isOn:Binding(get:{app.notifyLow},set:app.setNotifications))
                Divider()
                settingPicker(L("提醒阈值","Alert threshold"),selection:$app.lowThreshold,
                    choices:Array(Set([10,15,20,25,30,app.lowThreshold])).sorted().map { .init($0,"\($0)%") })
                    .disabled(!app.notifyLow)
            }
            settingsGroup(L("健康","Health")) {
                settingToggle(L("启用健康功能","Enable health features"),
                    helpText:L("仅在本机统计所选耳机的使用情况。关闭后停止统计和同步，保留本地记录和耳机设置。","Track the selected headphones on this Mac only. Turning this off stops tracking and sync without changing history or device settings."),
                    isOn:Binding(get:{app.health.enabled},set:app.enableHealth))
                if app.health.enabled {
                    Divider()
                    settingAction(L("健康与提醒","Health & reminders"),symbol:"chevron.right") { navigation.open(.health) }
                }
            }
            settingsGroup(L("设备","Device")) {
                settingAction(L("设备信息","Device info"),symbol:"chevron.right") { navigation.open(.device) }
                Divider()
                settingAction(L("为我的设备适配…","Set up my device…"),symbol:"arrow.up.right") {
                    if !NSWorkspace.shared.open(AppIdentity.helperURL) {
                        app.error=L("无法打开下载页，请在 GitHub Releases 中下载 HeySound Helper。","Open GitHub Releases to download HeySound Helper.")
                    }
                }
                .help(L("从 GitHub 下载 HeySound Helper","Download HeySound Helper from GitHub"))
                Divider()
                settingPicker(L("设备型号","Device model"),helpText:app.modelOverrideAllowed == false ? L("此品牌按型号自动识别协议，不能手动切换型号。","This brand selects its protocol automatically by model; manual overrides are unavailable.") : L("仅在自动识别错误时手动指定。功能仍需耳机响应确认。","Override only if automatic identification is incorrect. Features still require device responses."),isDisabled:app.modelOverrideAllowed != true || app.operationBusy,
                    selection:Binding(get:{app.overrideID ?? "auto"},set:{app.overrideID=$0 == "auto" ? nil : $0}),
                    choices:[.init("auto",L("自动识别","Automatic"))]+app.modelChoices)
            }
            if let warning=app.overrideWarning {
                Text(warning).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            UpdatesSection(app:app)
        }
    }
    private func settingsGroup<Content:View>(_ title:String,@ViewBuilder content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary).padding(.horizontal,12)
            VStack(alignment:.leading,spacing:0,content:content).card(verticalPadding:6)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func settingRow<Control:View>(_ title:String,helpText:String? = nil,@ViewBuilder control:() -> Control) -> some View {
        HStack(spacing:12) {
            SettingsLabel(title:title,helpText:helpText)
            Spacer(minLength:0)
            control()
        }.frame(maxWidth:.infinity,minHeight:30,alignment:.leading)
    }
    private func settingPicker<Value:Hashable>(_ title:String,helpText:String? = nil,isDisabled:Bool = false,selection:Binding<Value>,choices:[SettingsChoice<Value>]) -> some View {
        settingRow(title,helpText:helpText) {
            SettingsMenu(title:title,choices:choices,selection:selection,enabled:!isDisabled).frame(width:132)
        }
    }
    private func settingToggle(_ title:String,helpText:String? = nil,isOn:Binding<Bool>) -> some View {
        settingRow(title,helpText:helpText) {
            Toggle(title,isOn:isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).fixedSize()
        }
    }
    private func settingAction(_ title:String,symbol:String,action:@escaping () -> Void) -> some View {
        SettingsActionRow(title:title,symbol:symbol,action:action)
    }
    @ViewBuilder private var messages:some View {
        if !app.pausedForSetup, !app.pendingRestorations.isEmpty {
            let names = app.pendingRestorations.map(\.title).joined(separator: " · ")
            Label(L("上次测试未确认恢复，请在耳机上检查并在 Helper 中确认。","Check the setting on your headphones, then confirm restoration in Helper.") + " " + names,
                  systemImage:"exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
        }
        if let error=app.error {
            HStack(alignment:.top,spacing:7) {
                Image(systemName:"exclamationmark.circle").foregroundStyle(.orange)
                Text(error).font(.caption).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(.orange.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
        }
        if page == .settings, let notice=app.notice {
            Text(notice).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
    }
    @ViewBuilder private var footer:some View {
        if page == .settings {
            SettingsFooter(app:app)
        } else {
            standardFooter
        }
    }
    private var standardFooter:some View {
        HStack(spacing:8) {
            Button { navigation.open(.settings) } label: {
                Image(systemName:"gearshape").font(.system(size:13))
                    .frame(width:24,height:28).contentShape(Rectangle())
            }
                .help(L("HeyBuds 设置","HeyBuds Settings")).accessibilityLabel(L("HeyBuds 设置","HeyBuds Settings"))
            if app.ready {
                RefreshButton(app:app)
            }
            Spacer()
            Button { NSApplication.shared.terminate(nil) } label: {
                Text(L("退出","Quit")).font(.system(size:11))
                    .frame(minWidth:28,minHeight:28).contentShape(Rectangle())
            }
        }.frame(height:30)
            .overlay(alignment:.center) {
                // Reuse the space between the footer controls without affecting layout.
                Text(footerHintText ?? " ")
                    .font(.system(size:10.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                    .frame(width:196,height:30)
                    .opacity(footerHintText == nil ? 0 : 1)
                    .accessibilityHidden(footerHintText == nil).allowsHitTesting(false)
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration:0.15),value:footerHintText)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).padding(.top,3)
    }
    private var offlineNote:some View { Text(L("控制通道未连接。","Control channel is disconnected.")).foregroundStyle(.secondary) }
    private func navRow(_ title:String,symbol:String,target:PanelNavigation.Page) -> some View {
        Button { navigation.open(target) } label: {
            HStack(spacing:10) {
                Image(systemName:symbol).frame(width:18).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
            }.padding(.vertical,4).card().contentShape(RoundedRectangle(cornerRadius:16))
        }.buttonStyle(PanelRowStyle())
    }
    private func featureToggle(_ feature:FeatureDefinition,title:String,detail:String?,symbol:String? = nil) -> some View {
        HStack(spacing:9) {
            if let symbol { Image(systemName:symbol).frame(width:18).foregroundStyle(.secondary) }
            SettingsLabel(title:title,helpText:detail)
            Spacer(minLength:12)
            if app.state.switches[feature.switchID] != nil {
                Toggle(title,isOn:Binding(get:{app.state.switches[feature.switchID] ?? false},set:{ enabled in app.perform { try await $0.setFeature(feature,enabled:enabled) } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).fixedSize()
                    .disabled(app.operationBusy || app.session?.canSetFeature(feature) != true)
                    .help(app.session?.canSetFeature(feature) == true ? title : L("耳机尚未开放此设置。","This setting is not currently available from the earbuds."))
                    .accessibilityValue(app.state.switches[feature.switchID] == true ? L("开启","On") : L("关闭","Off"))
            } else {
                Text(L("未上报","Not reported")).font(.system(size:10)).foregroundStyle(.secondary)
                    .frame(width:44,height:20)
            }
        }.padding(.vertical,5).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func infoRow(_ name:String,_ value:String) -> some View {
        HStack(alignment:.top) { Text(name).foregroundStyle(.secondary); Spacer(minLength:10); Text(value).multilineTextAlignment(.trailing).textSelection(.enabled) }
    }
}

struct PanelNavigationHeader:View {
    let title:String
    let onBack:() -> Void
    var body:some View {
        HStack(spacing:10) {
            Button(action:onBack) {
                Image(systemName:"chevron.left").font(.system(size:12,weight:.semibold)).frame(width:24,height:24)
            }.buttonStyle(.glass).buttonBorderShape(.circle)
                .help(L("返回","Back")).accessibilityLabel(L("返回","Back"))
            Text(title).font(.system(size:16,weight:.semibold))
            Spacer(minLength:0)
        }
    }
}

struct SettingsHelpText:View {
    let title:String, text:String
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.system(size:13,weight:.semibold))
            Text(text).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
        }.frame(width:240,alignment:.leading).padding(14)
    }
}

struct SettingsLabel:View {
    let title:String
    var helpText:String? = nil
    @ViewState<Bool> private var showingHelp=false
    var body:some View {
        HStack(spacing:4) {
            Text(title).font(.system(size:13,weight:.regular)).fixedSize(horizontal:false,vertical:true)
            if let helpText {
                Button { showingHelp.toggle() } label: {
                    Image(systemName:"info.circle").font(.system(size:11)).foregroundStyle(.secondary).frame(width:18,height:22)
                }.buttonStyle(.plain).help(helpText)
                    .accessibilityLabel(title+L("说明"," information"))
                    .accessibilityHint(L("显示此设置的说明。","Show information about this setting."))
                    .popover(isPresented:$showingHelp,arrowEdge:.top) { SettingsHelpText(title:title,text:helpText) }
            }
        }.layoutPriority(1)
    }
}

struct SettingsActionRow:View {
    let title:String, symbol:String
    var detail:String?=nil
    let action:() -> Void
    var body:some View {
        Button(action:action) {
            HStack(spacing:12) {
                Text(title).font(.system(size:13,weight:.regular)).fixedSize(horizontal:false,vertical:true).layoutPriority(1)
                Spacer(minLength:0)
                if let detail { Text(detail).font(.system(size:13,weight:.regular)).foregroundStyle(.secondary).monospacedDigit() }
                Image(systemName:symbol).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary).frame(width:16)
            }.frame(maxWidth:.infinity,minHeight:30,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(PanelRowStyle(cornerRadius:8))
    }
}

struct UpdatesSection:View {
    @Bindable var app:AppModel
    @ViewState private var showingDonation=false
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(L("关于","About")).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary).padding(.horizontal,12)
            VStack(spacing:8) {
                SettingsActionRow(title:L("检查更新…","Check for updates…"),symbol:"arrow.down.circle",detail:AppIdentity.version) {
                    NativeUpdater.shared.checkForUpdates()
                }.disabled(!NativeUpdater.shared.canCheckForUpdates).card(verticalPadding:6)
                Button { showingDonation=true } label: {
                    HStack(spacing:8) {
                        Image(systemName:"cup.and.saucer").frame(width:18)
                        Text(L("请作者喝杯咖啡","Buy the developer a coffee"))
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                    }.frame(minHeight:30).contentShape(Rectangle())
                }.buttonStyle(.plain).card(verticalPadding:6)
                    .popover(isPresented:$showingDonation,arrowEdge:.bottom) { DonationView() }
            }
        }
    }
}

struct SettingsFooter:View {
    @Bindable var app:AppModel
    @ViewState private var showingLicense=false
    private static let githubImage:NSImage = {
        let image=NSImage(contentsOf:Bundle.module.url(forResource:"GitHub",withExtension:"pdf")!)!
        image.isTemplate=true
        return image
    }()
    var body:some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:1) {
                Text(AppIdentity.name).font(.system(size:13,weight:.semibold)).foregroundStyle(.primary)
                Button { showingLicense=true } label: {
                    Text("GPL-3.0-or-later").font(.system(size:9)).foregroundStyle(.secondary)
                }.help(L("开源许可与第三方声明","License and third-party notices"))
                    .popover(isPresented:$showingLicense) { LicenseInfo() }
            }.fixedSize()
            Spacer(minLength:0)
            if app.ready {
                RefreshButton(app:app)
            }
            Button { NSWorkspace.shared.open(AppIdentity.projectURL) } label: {
                Image(nsImage:Self.githubImage).resizable().scaledToFit().frame(width:16,height:16).frame(width:24,height:28)
            }.help(L("GitHub 项目","GitHub project")).accessibilityLabel(L("在 GitHub 查看 HeyBuds","View HeyBuds on GitHub"))
            Button { app.exportDiagnostics() } label: {
                Image(systemName:"stethoscope").font(.system(size:13)).frame(width:24,height:28)
            }.help(L("导出诊断…","Export diagnostics…")).accessibilityLabel(L("导出诊断","Export diagnostics"))
            Button { NSApplication.shared.terminate(nil) } label: {
                Text(L("退出","Quit")).font(.system(size:11)).frame(minWidth:28,minHeight:28)
            }
        }.buttonStyle(.plain).foregroundStyle(.secondary).frame(height:32).padding(.top,3)
    }
}

private struct LicenseInfo:View {
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(L("开源许可","Open-source license")).font(.headline)
            Text(L("HeyBuds 代码采用 GPL-3.0-or-later。包含的第三方组件及其版权归属见第三方声明，组合发行适用 GPL 第 3 版。软件不提供担保；你可以按许可证条款复制、修改与再分发。","HeyBuds code is licensed under GPL-3.0-or-later. See the third-party notices for component copyrights; the combined distribution is under GPL version 3. This software comes without warranty. You may copy, modify and redistribute it under the license terms."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button(L("完整许可","Full license")) { openNotice("LICENSE") }
                Button(L("第三方声明","Third-party notices")) { openNotice("THIRD_PARTY_NOTICES.md") }
            }.controlSize(.small)
        }.padding(16).frame(width:290)
    }
    private func openNotice(_ name:String) {
        let local=Bundle.main.resourceURL?.appendingPathComponent(name)
        let url=local.flatMap { FileManager.default.fileExists(atPath:$0.path) ? $0 : nil }
            ?? AppIdentity.projectURL.appendingPathComponent("blob/main/"+name)
        NSWorkspace.shared.open(url)
    }
}

struct DonationView:View {
    @ViewState private var selection:DonationOption
    private static let codes:[URL:CGImage]=Dictionary(uniqueKeysWithValues:DonationOption.options.compactMap { option in
        option.makeQRCode().map { (option.codeURL,$0) }
    })
    init(selection:DonationOption=DonationOption.options[1]) {
        _selection=State(initialValue:selection)
    }
    var body:some View {
        VStack(spacing:12) {
            Text(L("请作者喝杯咖啡","Buy the developer a coffee")).font(.headline)
                .frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:5) {
                ForEach(DonationOption.options) { option in
                    Button { selection=option } label: {
                        Text(option.label).font(.system(size:12,weight:.medium)).monospacedDigit()
                            .fixedSize().frame(maxWidth:.infinity,minHeight:28).padding(.horizontal,5)
                    }.buttonStyle(.plain)
                        .background(selection == option ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(selection == option ? Color.accentColor : .clear,lineWidth:1))
                        .accessibilityAddTraits(selection == option ? [.isSelected] : [])
                }
            }
            if let image=Self.codes[selection.codeURL] {
                Image(image,scale:1,label:Text(L("支付宝收款码，","Alipay payment QR code, ")+selection.label))
                    .interpolation(.none).resizable().scaledToFit()
                    .frame(width:222,height:222).background(.white)
            } else {
                ContentUnavailableView(L("收款码暂不可用","Payment code unavailable"),systemImage:"qrcode")
                    .frame(height:222)
            }
            VStack(spacing:4) {
                Text(selection.label).font(.system(size:16,weight:.semibold)).monospacedDigit()
                Text(L("请使用支付宝扫一扫","Scan with the Alipay app"))
                    .font(.callout).foregroundStyle(.secondary)
                if selection.amount == nil {
                    Text(L("扫码后输入想支持的金额","Enter your preferred amount after scanning"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(16).frame(width:300)
    }
}

func gestureLabel(_ value:UInt8) -> String { [1:L("单击","Single press"),2:L("双击","Double press"),3:L("三击","Triple press"),4:L("长按","Hold"),5:L("滑动","Swipe")][Int(value)] ?? L("手势 ","Gesture ")+String(value) }
func actionLabel(_ value:UInt8,family:EarbudFamily?=nil) -> String {
    if family == .xiaomi,let label=[0x30:L("增大音量","Volume up"),0x31:L("减小音量","Volume down"),0x32:L("切换降噪模式","Cycle noise modes"),0x33:L("截图","Screenshot")][Int(value)] { return label }
    return [0:L("无","None"),1:L("播放／暂停","Play / pause"),3:L("语音助手","Voice assistant"),5:L("上一首","Previous track"),6:L("下一首","Next track"),7:L("音量","Volume"),10:L("切换歌曲","Skip track"),11:L("增大音量","Volume up"),12:L("减小音量","Volume down"),17:L("游戏模式","Game mode")][Int(value)] ?? L("操作 ","Action ")+String(value)
}

private struct PanelRowStyle: ButtonStyle {
    var cornerRadius: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.1 : hovering ? 0.05 : 0),
                        in:RoundedRectangle(cornerRadius:cornerRadius,style:.continuous))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:hovering)
            .animation(reduceMotion ? nil : .smooth(duration:0.14),value:configuration.isPressed)
    }
}

private struct RefreshButton: View {
    let app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = app.operation == .refresh
        let label = active ? L("正在刷新…","Refreshing…") : L("刷新状态","Refresh state")
        Button(action:app.performRefresh) {
            Image(systemName:"arrow.clockwise").font(.system(size:12,weight:.medium))
                .symbolEffect(.rotate,isActive:active && !reduceMotion)
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width:24,height:28).contentShape(Rectangle())
        }.disabled(app.operationBusy).help(label).accessibilityLabel(label)
    }
}
