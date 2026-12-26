import HeyBudsKit
import AppKit
import SwiftUI
import QuartzCore
import HeyBudsBluetooth
import HeyBudsProtocol

struct OutputVolumeView:View {
    let route:BluetoothAudioRoute?
    let service:SystemAudio.VolumeService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var sample:(route:BluetoothAudioRoute,level:SystemAudio.Level)?
    var body:some View {
        HStack(spacing:10) {
            let level = sample?.route == route ? sample?.level.value : nil
            Image(systemName:level == 0 ? "speaker.fill" : "speaker.wave.3.fill",variableValue:Double(level ?? 0.5))
                .frame(width:18).foregroundStyle(.secondary).accessibilityHidden(true)
            if let route, let sample, route == sample.route {
                let level=sample.level
                Slider(value:Binding(get:{ Double(level.value) },set:{ value in
                    self.sample=service.set(Float(value),route).map { (route,$0) }
                }),in:0...1).disabled(!level.writable)
                    .accessibilityLabel(L("耳机音量","Headphone volume"))
                Text(level.value,format:.percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width:40,alignment:.trailing)
                    .contentTransition(reduceMotion ? .identity : .numericText(value:Double(level.value)*100))
                    .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:level.value)
                    .accessibilityHidden(true)
            } else {
                Text(L("系统音量不可用","System volume unavailable")).foregroundStyle(.secondary)
                Spacer()
            }
        }.font(.system(size:12)).frame(height:22)
        .task(id:route) {
            sample=nil
            guard let route else { return }
            for await _ in service.changes(route) {
                guard !Task.isCancelled else { return }
                let level=service.level(route)
                if sample?.level != level { sample=level.map { (route,$0) } }
            }
        }
    }
}

struct ConnectionTipView:View {
    private static let contentSize=NSSize(width:336,height:164)
    // Keep the antialiased material edge inside the transparent window bounds.
    static let size=NSSize(width:340,height:168)
    @Bindable var app:AppModel
    let device:DeviceCandidate?
    var preview=false
    var disconnected=false
    let onOpen:() -> Void
    let onClose:() -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var name:String {
        guard let device else { return "HeyBuds" }
        return app.candidates.first(where:{$0.id == device.id})?.name ?? device.name
    }
    private var deviceModel:DeviceModel? {
        guard let device else { return nil }
        if device.id == app.selectedID { return app.model }
        return device.model(in:app.catalog)
    }
    private var connected:Bool { device.map { d in app.knownConnectedDevices.contains(where:{$0.id == d.id}) } ?? false }
    private var batteries: BatteryDisplay {
        if connected, app.ready, device?.id == app.selectedID { return app.batteryDisplay }
        return BatteryDisplay(model:deviceModel)
    }
    private var showsBattery: Bool { device?.id != app.selectedID || app.showsBattery }
    private var statusText:String {
        if disconnected { return L("已断开","Disconnected") }
        if preview && !connected { return L("连接提示预览","Connection preview") }
        if device?.systemAudioOnly == true { return L("已连接","Connected") }
        if showsBattery, !batteries.hasEarbudReading, device?.id == app.selectedID {
            return app.connecting ? L("已连接 · 正在读取电量…","Connected · Reading battery…") : L("已连接 · 等待电量","Connected · Waiting for battery")
        }
        return L("已连接","Connected")
    }
    private var header:some View {
        HStack(spacing:10) {
            Image(systemName:device?.systemAudioOnly == true || deviceModel?.singleBattery == true ? "headphones" : EarbudIcon.pair).font(.system(size:28)).frame(width:44,height:36)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:5) {
                    Circle().fill(connected ? Color.green : .secondary).frame(width:5,height:5)
                    Text(statusText).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength:0)
        }.padding(.trailing,28)
    }
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:24, style:.continuous)
        Group {
            if reduceTransparency {
                content.background(Color(nsColor:.windowBackgroundColor), in:shape)
            } else {
                content.glassEffect(.regular, in:shape)
            }
        }
            .padding(2)
            .font(.system(size:13,weight:.regular))
            .preferredColorScheme(app.appearance == "dark" ? .dark : app.appearance == "light" ? .light : nil)
    }
    private var content:some View {
        ZStack(alignment:.topTrailing) {
            if device?.systemAudioOnly == true || disconnected {
                VStack(alignment:.leading,spacing:14) {
                    Button(action:onOpen) { header.contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(name + ", " + statusText)
                        .accessibilityHint(L("打开控制面板","Open control panel"))
                    if !disconnected, connected, let device {
                        OutputVolumeView(route:app.candidates.first(where:{$0.id == device.id})?.audioRoute,service:app.volume)
                    }
                }.padding(.horizontal,16).padding(.vertical,14)
                    .frame(width:Self.contentSize.width,height:compactHeight,alignment:disconnected ? .leading : .topLeading)
            } else {
                Button(action:onOpen) {
                    VStack(spacing:12) {
                        header
                        if showsBattery {
                            BatteryRow(display:batteries,threshold:app.lowThreshold,compact:true)
                        } else {
                            Label(L("此设备不提供电量信息","Battery information unavailable"),systemImage:"battery.0percent")
                                .foregroundStyle(.secondary).frame(maxHeight:.infinity)
                        }
                    }.padding(.horizontal,16).padding(.vertical,14)
                        .frame(width:Self.contentSize.width,height:Self.contentSize.height,alignment:.top)
                        .contentShape(RoundedRectangle(cornerRadius:24))
                }.buttonStyle(.plain)
                    .accessibilityLabel(name + L("，",", ") + statusText)
                    .accessibilityValue(showsBattery ? batteries.accessibilityValue : L("无电量信息","Battery unavailable"))
                    .accessibilityHint(L("打开控制面板","Open control panel"))
            }
            Button(action:onClose) {
                Image(systemName:"xmark").font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
                    .frame(width:22,height:22).background(.quaternary.opacity(0.55),in:Circle())
                    .frame(width:28,height:28).contentShape(Circle())
            }.buttonStyle(.plain).padding(.top,18).padding(.trailing,12)
                .help(L("关闭连接提示","Dismiss connection pop-up"))
                .accessibilityLabel(L("关闭连接提示","Dismiss connection pop-up"))
        }
    }
    private var compactHeight:CGFloat { Self.size(for:device,disconnected:disconnected).height-4 }
    static func size(for device:DeviceCandidate?,disconnected:Bool) -> NSSize {
        NSSize(width:size.width,height:disconnected ? 78 : device?.systemAudioOnly == true ? 110 : size.height)
    }
}

struct ConnectionTipPreviewView:View {
    @Bindable var app:AppModel
    var body:some View { ConnectionTipView(app:app,device:app.candidate,preview:true,onOpen:{},onClose:{}) }
}

private final class ConnectionNotificationPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

@MainActor final class ConnectionToastController {
    private var panel:ConnectionNotificationPanel?
    private var dismissal:Task<Void,Never>?
    private var waitingForBatterySince:ContinuousClock.Instant?
    private(set) var deviceID:String?
    private(set) var preview=false
    private(set) var disconnected=false
    private(set) var presentationCount=0
    var onDismiss:(() -> Void)?
    // Reserve the queue slot until the outgoing panel is actually off screen.
    var isShown:Bool { panel != nil }

    func show(app:AppModel,device:DeviceCandidate?,preview:Bool,disconnected:Bool=false,anchor:NSRect?,onOpen:@escaping () -> Void) {
        dismiss(animated:false,notify:false)
        presentationCount += 1
        self.deviceID=device?.id; self.preview=preview; self.disconnected=disconnected
        let size=ConnectionTipView.size(for:device,disconnected:disconnected)
        let panel=ConnectionNotificationPanel(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title="HeyBuds · Connection"; panel.isReleasedWhenClosed=false
        panel.animationBehavior = .none
        panel.level = .statusBar; panel.isOpaque=false; panel.backgroundColor = .clear; panel.hasShadow=true
        panel.appearance=app.appearance == "dark" ? NSAppearance(named:.darkAqua) : app.appearance == "light" ? NSAppearance(named:.aqua) : nil
        panel.hidesOnDeactivate=false; panel.isFloatingPanel=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.contentView=NSHostingView(rootView:ConnectionTipView(app:app,device:device,preview:preview,disconnected:disconnected,
            onOpen:{ [weak self,weak panel] in
                guard let panel, self?.panel === panel, !panel.ignoresMouseEvents else { return }
                onOpen()
            },onClose:{ [weak self,weak panel] in
                guard let panel, self?.panel === panel else { return }
                self?.dismiss()
            }))
        let anchorScreen=anchor.flatMap { rect in
            rect.isEmpty ? nil : NSScreen.screens.first { $0.frame.contains(NSPoint(x:rect.midX,y:rect.midY)) }
        }
        let screen=anchorScreen ?? NSScreen.main
        let menuFrame=anchorScreen == nil ? nil : anchor
        let visible=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1280,height:800)
        let x=min(max((menuFrame?.midX ?? visible.maxX-size.width/2-12)-size.width/2,visible.minX+12),visible.maxX-size.width-12)
        let y=max(visible.minY+12,min(menuFrame?.minY ?? visible.maxY,visible.maxY)-size.height-12)
        let scale=screen?.backingScaleFactor ?? 1
        let origin=NSPoint(x:(x*scale).rounded()/scale,y:(y*scale).rounded()/scale)
        let target=NSRect(origin:origin,size:size)
        let reduceMotion=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx:0,dy:4),display:false)
        panel.alphaValue=reduceMotion ? 1 : 0
        self.panel=panel; panel.orderFrontRegardless()
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration=0.20; context.timingFunction=CAMediaTimingFunction(name:.easeOut)
                panel.animator().alphaValue=1; panel.animator().setFrame(target,display:true)
            }
        }
        let now = ContinuousClock.now
        if !disconnected, let device, !device.systemAudioOnly { waitingForBatterySince=now }
        scheduleDismissal(at:now + .seconds(disconnected ? 4 : 8))
        batteryDidChange(in:app)
    }
    func batteryDidChange(in app:AppModel) {
        guard let start=waitingForBatterySince, app.ready, app.selectedID == deviceID,
              !app.showsBattery || app.batteryDisplay.hasEarbudReading else { return }
        waitingForBatterySince=nil
        let deadline=min(start + .seconds(10), max(start + .seconds(5), ContinuousClock.now + .seconds(3)))
        scheduleDismissal(at:deadline)
    }
    private func scheduleDismissal(at deadline:ContinuousClock.Instant) {
        dismissal?.cancel()
        dismissal=Task { [weak self] in
            do { try await Task.sleep(until:deadline, clock:.continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }
    func dismiss(animated:Bool=true,notify:Bool=true) {
        waitingForBatterySince=nil
        dismissal?.cancel(); dismissal=nil
        guard let panel else { return }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finishDismissal(panel,notify:notify)
            return
        }
        guard !panel.ignoresMouseEvents else { return }
        panel.ignoresMouseEvents=true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration=0.15; context.timingFunction=CAMediaTimingFunction(name:.easeIn)
            panel.animator().alphaValue=0
        },completionHandler:{ [weak self] in
            Task { @MainActor in self?.finishDismissal(panel,notify:notify) }
        })
    }
    private func finishDismissal(_ panel:ConnectionNotificationPanel,notify:Bool) {
        // A new tip or opening the menu can interrupt an in-flight fade.
        guard self.panel === panel else { return }
        self.panel=nil; deviceID=nil
        panel.orderOut(nil)
        panel.contentView=nil
        if notify { onDismiss?() }
    }
    func snapshot(to url:URL) {
        guard let view=panel?.contentView, let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.layoutSubtreeIfNeeded(); view.cacheDisplay(in:view.bounds,to:bitmap)
        if let png=bitmap.representation(using:.png,properties:[:]) { try? png.write(to:url,options:.atomic) }
    }
}
