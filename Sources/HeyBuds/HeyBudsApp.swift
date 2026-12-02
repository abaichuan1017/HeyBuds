import SwiftUI
import AppKit
import UserNotifications
import HeyBudsProtocol
import HeyBudsBluetooth

@main struct HeyBudsApp:App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body:some Scene { Settings { EmptyView() } }
}

@MainActor final class AppDelegate:NSObject,NSApplicationDelegate,NSPopoverDelegate,UNUserNotificationCenterDelegate {
    private var model:AppModel!
    private var statusItem:NSStatusItem!
    private let popover=NSPopover()
    private var eventMonitor:Any?
    private var localMonitor:Any?
    private var observers:[NSObjectProtocol]=[]
    #if DEBUG
    private var previewWindow:NSWindow?
    #endif
    private var launchTask:Task<Void,Never>?
    private var showWhenReady=false
    private let connectionToast=ConnectionToastController()
    private var announcementTask:Task<Void,Never>?
    private var announcements:[(device:DeviceCandidate,disconnected:Bool)]=[]
    private var explicitAccess=false
    private lazy var connectedIcon=menuIcon(EarbudIcon.pair)
    private lazy var disconnectedIcon=menuIcon(EarbudIcon.enclosure)
    private func menuIcon(_ name:String) -> NSImage? {
        let image=NSImage(systemSymbolName:name,accessibilityDescription:AppIdentity.name)
        image?.isTemplate=true
        return image
    }
    private func configureStatusButton(_ button:NSStatusBarButton, connected:Bool, battery:String="") {
        button.target=self; button.action=#selector(togglePanel)
        button.image=connected ? connectedIcon : disconnectedIcon
        if button.image == nil {
            button.title=battery.isEmpty ? AppIdentity.name : battery
            button.imagePosition = .noImage
        } else {
            button.title=battery
            button.imagePosition=battery.isEmpty ? .imageOnly : .imageLeading
        }
        button.appearsDisabled = !connected
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.accessory)
        let otherControllers=[Bundle.main.bundleIdentifier ?? AppIdentity.bundleID,AppIdentity.legacyBundleID]
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier:$0) }
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard otherControllers.isEmpty else {
            if otherControllers.contains(where:{$0.bundleIdentifier == AppIdentity.legacyBundleID}) {
                let alert=NSAlert();alert.messageText=AppIdentity.name
                alert.informativeText="请先退出旧版 EncoBar，再打开 HeyBuds。 / Quit the legacy EncoBar before opening HeyBuds."
                alert.runModal()
            }
            NSApp.terminate(nil);return
        }
        AppIdentity.migrateLegacyPreferences()
        statusItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if let button=statusItem.button { configureStatusButton(button,connected:false) }
        showWhenReady=CommandLine.arguments.contains("--show")
        launchTask=Task { [weak self] in
            do {
                let catalog=try await Task.detached(priority:.userInitiated) { try ModelCatalog() }.value
                guard !Task.isCancelled else { return }
                self?.finishLaunching(catalog:catalog)
            } catch {
                guard !Task.isCancelled else { return }
                let alert=NSAlert(); alert.messageText=AppIdentity.name; alert.informativeText=error.localizedDescription
                alert.runModal(); NSApp.terminate(nil)
            }
        }
    }
    private func preparePanel() {
        guard popover.contentViewController == nil else { return }
        popover.behavior = .applicationDefined; popover.animates=true; popover.delegate=self
        let hosting=NSHostingController(rootView:PanelView(app:model,onHeightChange: { [weak self] height in
            guard let self else { return }
            let size=NSSize(width:360,height:height)
            if abs(self.popover.contentSize.height-height) > 0.5 { self.popover.contentSize=size }
        }))
        hosting.sizingOptions=[.preferredContentSize]
        popover.contentViewController=hosting
    }
    private func finishLaunching(catalog:ModelCatalog) {
        model=AppModel(catalog:catalog)
        model.onStatusChange = { [weak self] in self?.updateStatus() }
        model.onDeviceConnected = { [weak self] device in self?.announce(device,disconnected:false) }
        model.onDeviceDisconnected = { [weak self] device in self?.announce(device,disconnected:true) }
        model.onPreviewConnectionTip = { [weak self] in self?.previewConnectionTip() }
        model.updater.onWillPresentUI = { [weak self] in self?.dismissPanelForUpdate() }
        connectionToast.onDismiss = { [weak self] in self?.explicitAccess=false; self?.updateStatus() }
        UNUserNotificationCenter.current().delegate=self
        let center=NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.willSleep() }
        })
        observers.append(center.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.wake() }
        })
        updateStatus(); model.start()
        if showWhenReady { showPanel() }
        #if DEBUG
        // Developer-only native window for visual QA of a menu-bar accessory app.
        if CommandLine.arguments.contains("--window-preview") {
            NSApp.setActivationPolicy(.regular)
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:360,height:620),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.title="HeyBuds · Preview"; window.isReleasedWhenClosed=false
            if CommandLine.arguments.contains("--tip-preview") {
                window.setContentSize(ConnectionTipView.size)
                window.contentViewController=NSHostingController(rootView:ConnectionTipPreviewView(app:model))
            } else {
                window.contentViewController=NSHostingController(rootView:PanelView(app:model,onHeightChange: { [weak window] height in
                    window?.setContentSize(NSSize(width:360,height:height))
                }))
            }
            previewWindow=window; window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        }
        if let index=CommandLine.arguments.firstIndex(of:"--diagnose"), index+1 < CommandLine.arguments.count {
            let output=URL(fileURLWithPath:CommandLine.arguments[index+1])
            Task { [weak self] in
                for _ in 0..<40 {
                    try? await Task.sleep(for:.seconds(1))
                    guard let self else { return }
                    if self.model.ready, self.model.state.observedQueries.count >= 7 { break }
                }
                guard let self else { return }
                try? await Task.sleep(for:.milliseconds(500))
                if CommandLine.arguments.contains("--exercise"), self.model.ready, let session=self.model.session {
                    var checks:[[String:Any]]=[]
                    for mode in [HeyBudsProtocol.NoiseMode.transparency,.deep] {
                        do {
                            let outcome=try await session.setNoise(mode)
                            checks.append(["feature":"noise","requested":mode.rawValue,"outcome":outcome.rawValue,"observed":session.state.noise?.rawValue ?? "unknown"])
                        } catch { checks.append(["feature":"noise","requested":mode.rawValue,"error":error.localizedDescription]) }
                    }
                    if let preset=self.model.presets.first(where:{$0.id != self.model.state.eq}) {
                        do {
                            let outcome=try await session.setEQ(preset.id)
                            checks.append(["feature":"eq","requested":Int(preset.id),"outcome":outcome.rawValue,"observed":session.state.eq.map(Int.init) ?? -1])
                        } catch { checks.append(["feature":"eq","requested":Int(preset.id),"error":error.localizedDescription]) }
                    }
                    do {
                        var snapshot=self.diagnosticSnapshot(); snapshot["checks"]=checks
                        snapshot["note"]="Authorized hardware write/readback checks. No automatic restore requested. Listening, phone synchronization and sleep/wake remain unverified."
                        let data=try JSONSerialization.data(withJSONObject:snapshot,options:[.prettyPrinted,.sortedKeys]); try data.write(to:output,options:.atomic)
                    } catch { self.model.error=error.localizedDescription }
                } else {
                do { let data=try JSONSerialization.data(withJSONObject:self.diagnosticSnapshot(),options:[.prettyPrinted,.sortedKeys]); try data.write(to:output,options:.atomic) }
                catch { self.model.error=error.localizedDescription }
                }
                if let index=CommandLine.arguments.firstIndex(of:"--snapshot"), index+1 < CommandLine.arguments.count {
                    self.snapshot(to:URL(fileURLWithPath:CommandLine.arguments[index+1]))
                }
                if let index=CommandLine.arguments.firstIndex(of:"--tip-snapshot"), index+1 < CommandLine.arguments.count {
                    self.connectionToast.snapshot(to:URL(fileURLWithPath:CommandLine.arguments[index+1]))
                }
            }
        }
        #endif
    }
    #if DEBUG
    private func snapshot(to url:URL) {
        guard let view=previewWindow?.contentViewController?.view ?? popover.contentViewController?.view else { return }
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        if let data=bitmap.representation(using:.png,properties:[:]) { try? data.write(to:url,options:.atomic) }
    }
    private func diagnosticSnapshot() -> [String:Any] {
        var value=model.diagnosticSnapshot()
        value["statusItemVisible"]=statusItem.isVisible
        value["connectionTipVisible"]=connectionToast.isShown
        value["connectionTipPresentationCount"]=connectionToast.presentationCount
        return value
    }
    #endif
    private func updateStatus() {
        guard let statusItem, let model else { return }
        let connected=model.knownConnectedDevices
        let connectedIDs=Set(connected.map(\.id))
        let tipsEnabled=model.connectionTips && model.phase != "sleeping"
        let first=announcements.first?.device.id
        announcements.removeAll { !tipsEnabled || connectedIDs.contains($0.device.id) == $0.disconnected }
        if first != announcements.first?.device.id { announcementTask?.cancel(); announcementTask=nil }
        if connectionToast.isShown, !connectionToast.preview,
           !tipsEnabled || connectionToast.deviceID.map(connectedIDs.contains) == connectionToast.disconnected {
            connectionToast.dismiss(animated:false,notify:false)
        }
        showNextAnnouncement()
        let hasConnection = !connected.isEmpty || model.ready
        let visible=ConnectionPresence.showsStatusItem(background:model.backgroundMode,hasConnection:hasConnection,
            explicitAccess:explicitAccess || popover.isShown || connectionToast.isShown)
        if statusItem.isVisible != visible { statusItem.isVisible=visible }
        guard let button=statusItem.button else { return }
        var battery=""
        if model.menuBattery, model.ready {
            battery=(model.state.batteries.sorted(by:{$0.key.rawValue < $1.key.rawValue}).map { $0.value } + model.state.unassignedBatteries.sorted(by:{$0.key < $1.key}).map { $0.value }).map { "\($0.percent)%" }.joined(separator:" ")
        }
        configureStatusButton(button,connected:hasConnection,battery:battery)
        button.toolTip="HeyBuds · \(model.status)"
        button.setAccessibilityLabel("HeyBuds · \(model.status)")
        // Explicit local QA mode: expose the real AppKit visibility, without any
        // device identifiers, so hidden/reopen behavior can be verified safely.
        #if DEBUG
        if CommandLine.arguments.contains("--live-diagnose"),
           let index=CommandLine.arguments.firstIndex(of:"--diagnose"), index+1 < CommandLine.arguments.count,
           let data=try? JSONSerialization.data(withJSONObject:diagnosticSnapshot(),options:[.prettyPrinted,.sortedKeys]) {
            try? data.write(to:URL(fileURLWithPath:CommandLine.arguments[index+1]),options:.atomic)
        }
        #endif
    }
    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        showPanel()
    }
    private func showPanel() {
        guard model != nil else { showWhenReady=true; return }
        showWhenReady=false
        clearAnnouncements()
        explicitAccess=true; updateStatus()
        connectionToast.dismiss(animated:false,notify:false)
        guard !popover.isShown else { return }
        DispatchQueue.main.async { [weak self] in self?.presentPanel() }
    }
    private func presentPanel() {
        guard let button=statusItem.button else { return }
        guard !popover.isShown else { return }
        preparePanel()
        Task { await model.panelOpened() }; model.interactive=true
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        popover.contentViewController?.view.window?.makeKey()
        eventMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in self?.popover.performClose(nil) }
        localMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard event.keyCode == 53,let self,
                  let panelWindow=self.popover.contentViewController?.view.window,
                  event.window === panelWindow else { return event }
            self.popover.performClose(nil); return nil
        }
    }
    private func dismissPanelForUpdate() {
        guard popover.isShown else { return }
        // Finish closing the higher-level popover before Sparkle shows its window.
        let animates=popover.animates
        popover.animates=false
        popover.performClose(nil)
        popover.animates=animates
    }
    func popoverDidClose(_ notification:Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }; eventMonitor=nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor=nil
        model.interactive=false; explicitAccess=false; updateStatus()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool {
        showPanel(); return false
    }
    private var statusAnchor:NSRect? {
        guard statusItem.isVisible, let button=statusItem.button, let window=button.window, window.isVisible else { return nil }
        return window.convertToScreen(button.convert(button.bounds,to:nil))
    }
    private func clearAnnouncements() {
        announcementTask?.cancel(); announcementTask=nil; announcements.removeAll()
    }
    private func announce(_ device:DeviceCandidate,disconnected:Bool) {
        guard model.connectionTips, !popover.isShown else { return }
        announcements.append((device,disconnected))
        showNextAnnouncement()
    }
    private func showNextAnnouncement() {
        guard announcementTask == nil, !connectionToast.isShown, !popover.isShown,
              let event=announcements.first else { return }
        announcementTask=Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let device=event.device
            if !device.systemAudioOnly && !event.disconnected {
                for _ in 0..<12 {
                    if self.model.ready, self.model.selectedID == device.id,
                       (!self.model.state.batteries.isEmpty || !self.model.state.unassignedBatteries.isEmpty) { break }
                    try? await Task.sleep(for:.milliseconds(200))
                    guard !Task.isCancelled else { return }
                }
            }
            self.announcementTask=nil
            self.announcements.removeFirst()
            guard self.model.connectionTips, !self.popover.isShown,
                  self.model.knownConnectedDevices.contains(where:{$0.id == device.id}) != event.disconnected else {
                self.showNextAnnouncement(); return
            }
            self.connectionToast.show(app:self.model,device:device,preview:false,disconnected:event.disconnected,
                                      anchor:self.statusAnchor,onOpen:{ [weak self] in
                guard let self else { return }
                if self.model.candidates.contains(where:{$0.id == device.id}) { self.model.select(device.id) }
                self.showPanel()
            })
            self.updateStatus()
        }
    }
    private func previewConnectionTip() {
        clearAnnouncements()
        let device=model.knownConnectedDevices.first(where:{$0.id == model.selectedID}) ?? model.knownConnectedDevices.first ?? model.candidate
        connectionToast.show(app:model,device:device.map(model.tipDevice),preview:true,anchor:statusAnchor,onOpen:{ [weak self] in self?.showPanel() })
        popover.performClose(nil); updateStatus()
    }
    func applicationWillTerminate(_ notification:Notification) {
        launchTask?.cancel()
        announcementTask?.cancel(); connectionToast.dismiss(animated:false,notify:false)
        model?.stop()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound])
    }
}
