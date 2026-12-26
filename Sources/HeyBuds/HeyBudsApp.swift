import HeyBudsKit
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
    private var applicationLease: SessionLease?
    private var model:AppModel!
    private var statusItem:NSStatusItem?
    private let popover=NSPopover()
    private let panelPlacement=MenuPanelPlacement()
    private var eventMonitor:Any?
    private var localMonitor:Any?
    private var observers:[NSObjectProtocol]=[]
    #if DEBUG
    private var previewWindow:NSWindow?
    #endif
    private var launchTask:Task<Void,Never>?
    private var showWhenReady=false
    private let connectionToast=ConnectionToastController()
    private var announcements:[(device:DeviceCandidate,disconnected:Bool)]=[]
    private var panelRequest:Task<Void,Never>?
    private lazy var connectedIcon=menuIcon(EarbudIcon.pair)
    private lazy var disconnectedIcon=menuIcon(EarbudIcon.enclosure)
    private func menuIcon(_ name:String) -> NSImage? {
        let image=NSImage(systemSymbolName:name,accessibilityDescription:AppIdentity.name)
        image?.isTemplate=true
        return image
    }
    private func configureStatusButton(_ button:NSStatusBarButton, connected:Bool, battery:String="") {
        let image=connected ? connectedIcon : disconnectedIcon
        let title=image == nil && battery.isEmpty ? AppIdentity.name : battery
        let position:NSControl.ImagePosition = image == nil ? .noImage : battery.isEmpty ? .imageOnly : .imageLeading
        if button.target !== self { button.target=self; button.action=#selector(togglePanel) }
        if button.image !== image { button.image=image }
        if button.title != title { button.title=title }
        if button.imagePosition != position { button.imagePosition=position }
        let disabled = !connected
        if button.appearsDisabled != disabled { button.appearsDisabled=disabled }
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
        applicationLease = SessionLease(.application)
        if applicationLease == nil, case .held = SessionLease.status(.application) {
            NSApp.terminate(nil); return
        }
        AppIdentity.migrateLegacyPreferences()
        showWhenReady=showWhenReady || CommandLine.arguments.contains("--show")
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
        model=AppModel(catalog:catalog,sharedDirectory:SessionLease.directory)
        model.onStatusChange = { [weak self] in self?.updateStatus() }
        model.onDeviceConnected = { [weak self] device in self?.announce(device,disconnected:false) }
        model.onDeviceDisconnected = { [weak self] device in self?.announce(device,disconnected:true) }
        model.onPreviewConnectionTip = { [weak self] in self?.previewConnectionTip() }
        NativeUpdater.shared.onWillPresentUI = { [weak self] in self?.dismissPanel() }
        connectionToast.onDismiss = { [weak self] in self?.updateStatus() }
        UNUserNotificationCenter.current().delegate=self
        let center=NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelPanelRequest(); self?.model.willSleep() }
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
        value["statusItemVisible"]=statusItem?.isVisible == true
        value["connectionTipVisible"]=connectionToast.isShown
        value["connectionTipPresentationCount"]=connectionToast.presentationCount
        return value
    }
    #endif
    private func updateStatus() {
        guard let model else { return }
        let connected=model.knownConnectedDevices
        let connectedIDs=Set(connected.map(\.id))
        let tipsEnabled=model.connectionTips && model.phase != "sleeping"
        announcements.removeAll { !tipsEnabled || connectedIDs.contains($0.device.id) == $0.disconnected }
        if connectionToast.isShown, !connectionToast.preview,
           !tipsEnabled || connectionToast.deviceID.map(connectedIDs.contains) == connectionToast.disconnected {
            connectionToast.dismiss(animated:false,notify:false)
        }
        connectionToast.batteryDidChange(in:model)
        showNextAnnouncement()
        let hasConnection = !connected.isEmpty || model.ready
        let visible=ConnectionPresence.showsStatusItem(background:model.backgroundMode,hasConnection:hasConnection,
            explicitAccess:panelRequest != nil || popover.isShown || connectionToast.isShown)
        // Starting in background mode must not create, hide and immediately
        // re-host an otherwise unused menu item.
        if visible && statusItem == nil {
            statusItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        }
        if let statusItem, statusItem.isVisible != visible { statusItem.isVisible=visible }
        if visible, let button=statusItem?.button {
            let battery = model.menuBattery && model.ready ? model.batteryDisplay.menuText : ""
            configureStatusButton(button,connected:hasConnection,battery:battery)
            let label="HeyBuds · \(model.status)"
            if button.toolTip != label { button.toolTip=label; button.setAccessibilityLabel(label) }
        }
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
        if panelRequest != nil { cancelPanelRequest(); return }
        showPanel(fromClick:true)
    }
    private func showPanel(fromClick:Bool=false) {
        guard model != nil else { showWhenReady=true; return }
        showWhenReady=false
        guard panelRequest == nil, !popover.isShown else { return }
        announcements.removeAll()
        connectionToast.dismiss(animated:false,notify:false)
        eventMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in
            self?.cancelPanelRequest()
            self?.popover.performClose(nil)
        }
        panelRequest=Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.preparePanel()
            let shown=await MenuBarAnchor.presentWhenStable(fromClick:fromClick,position:{
                self.statusPosition
            },present:{ self.presentPanel() })
            guard !Task.isCancelled else { return }
            self.panelRequest=nil
            if !shown { self.endPanelAccess() }
        }
        updateStatus()
    }
    private func cancelPanelRequest() {
        guard let panelRequest else { return }
        panelRequest.cancel()
        self.panelRequest=nil
        if !popover.isShown { endPanelAccess() }
    }
    private func presentPanel() -> Bool {
        if !popover.isShown {
            guard let statusItem, statusItem.isVisible, let button=statusItem.button,
                  let position=MenuBarAnchor.position(of:button) else { return false }
            popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            position.show(popover,at:button)
            guard popover.isShown else { return false }
        }
        model.interactive=true
        Task { await model.panelOpened() }
        popover.contentViewController?.view.window?.makeKey()
        localMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard event.keyCode == 53,let self,
                  let panelWindow=self.popover.contentViewController?.view.window,
                  event.window === panelWindow else { return event }
            self.popover.performClose(nil); return nil
        }
        return true
    }
    private func dismissPanel() {
        cancelPanelRequest()
        guard popover.isShown else { return }
        // Finish closing the higher-level popover before opening a separate window.
        let animates=popover.animates
        popover.animates=false
        popover.performClose(nil)
        popover.animates=animates
    }
    func popoverDidShow(_ notification:Notification) {
        if let statusItem { panelPlacement.watch(popover,at:statusItem) }
    }
    func popoverWillClose(_ notification:Notification) {
        panelPlacement.stop()
    }
    func popoverDidClose(_ notification:Notification) {
        model.interactive=false
        endPanelAccess()
    }
    private func endPanelAccess() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }; eventMonitor=nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor=nil
        updateStatus()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool {
        showPanel(); return false
    }
    private var statusPosition:MenuBarAnchor.Position? {
        guard let statusItem, statusItem.isVisible, let button=statusItem.button else { return nil }
        return MenuBarAnchor.position(of:button)
    }
    private func announce(_ device:DeviceCandidate,disconnected:Bool) {
        guard model.connectionTips, panelRequest == nil, !popover.isShown else { return }
        announcements.append((device,disconnected))
        updateStatus()
    }
    private func showNextAnnouncement() {
        guard !connectionToast.isShown, !popover.isShown, !announcements.isEmpty else { return }
        let event=announcements.removeFirst()
        // The live view fills in battery readings when the control channel receives them.
        connectionToast.show(app:model,device:event.device,preview:false,disconnected:event.disconnected,
                             anchor:statusPosition?.frame,onOpen:{ [weak self] in
            guard let self else { return }
            if self.model.candidates.contains(where:{$0.id == event.device.id}) { self.model.select(event.device.id) }
            self.showPanel()
        })
    }
    private func previewConnectionTip() {
        announcements.removeAll()
        let device=model.knownConnectedDevices.first(where:{$0.id == model.selectedID}) ?? model.knownConnectedDevices.first ?? model.candidate
        connectionToast.show(app:model,device:device.map(model.tipDevice),preview:true,anchor:statusPosition?.frame,onOpen:{ [weak self] in self?.showPanel() })
        popover.performClose(nil); updateStatus()
    }
    func applicationWillTerminate(_ notification:Notification) {
        launchTask?.cancel()
        panelRequest?.cancel()
        panelPlacement.stop()
        connectionToast.dismiss(animated:false,notify:false)
        model?.stop()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound])
    }
}
