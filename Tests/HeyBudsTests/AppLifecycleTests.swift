@testable import HeyBudsKit
import Foundation
import SwiftUI
import Testing
import HeyBudsBluetooth
import HeyBudsProtocol
@testable import HeyBuds

@MainActor private final class Latch {
    var continuation:CheckedContinuation<Void,Never>?
    var entered:Bool { continuation != nil }
    func wait() async { await withCheckedContinuation { continuation=$0 } }
    func release() { let c=continuation;continuation=nil;c?.resume() }
}

@MainActor private final class AppRadio:EarbudTransport {
    var onEvent:((TransportEvent)->Void)?
    let label="App lifecycle mock"
    var active=false
    var lastCommand:UInt16?
    var delayBattery:Latch?
    var delayNoise:Latch?
    var noiseWrites=0
    var noiseMask:UInt8=8
    var dual: UInt8?
    var dualWrites = 0
    func open() async throws { active=true }
    func close() { active=false }
    func send(_ bytes:Data) async throws {
        guard active else { throw ProtocolError.disconnected }
        var codec=OPOFrameCodec()
        for frame in codec.feed(bytes) {
            lastCommand=frame.command
            if frame.command == Command.battery,let delayBattery { await delayBattery.wait() }
            if frame.command == Command.setNoise {
                noiseWrites += 1
                if let delayNoise { await delayNoise.wait() }
            }
            guard active else { throw ProtocolError.disconnected }
            let payload:[UInt8]
            switch frame.command {
            case Command.capabilities:payload=[0]+Array(repeating:255,count:9)
            case Command.product:payload=[0,0x10,0xC4,6]
            case Command.battery:payload=[0,1,1,70]
            case Command.noise:payload=[0,1,1,noiseMask,0]
            case Command.switches: payload = dual.map { [0, 1, 0x11, $0] } ?? [0]
            case Command.setSwitch where dual != nil && frame.payload.count == 2 && frame.payload[0] == 0x11:
                dualWrites += 1
                dual = frame.payload[1]
                payload = [0]
            default:payload=[0]
            }
            onEvent?(.data(try OPOFrameCodec.encode(OPOFrame(command:frame.command | 0x8000,sequence:frame.sequence,payload:payload))))
        }
    }
}

@MainActor private func eventually(_ predicate:() -> Bool) async throws {
    let until=Date().addingTimeInterval(3)
    while !predicate(),Date() < until { try await Task.sleep(for:.milliseconds(1)) }
    try #require(predicate())
}

@MainActor private final class AppFixture {
    let suite="HeyBuds-lifecycle-tests-"+UUID().uuidString
    let defaults:UserDefaults
    var app:AppModel!
    var radios:[AppRadio]=[]
    let retry=Latch()
    let devices=[DeviceCandidate(id:"fixture-a",name:"OPPO Enco Air5 Pro",audioConnected:true,classicAddress:nil,family:.oppo),
                 DeviceCandidate(id:"fixture-b",name:"OPPO Enco Air5 Pro",audioConnected:true,classicAddress:nil,family:.oppo)]
    init(discover:((ModelCatalog) async -> [DeviceCandidate])?=nil, connectionError:Error?=nil, volume:SystemAudio.VolumeService?=nil,
         configure:(inout AppServices) -> Void = { _ in }) throws {
        defaults=try #require(UserDefaults(suiteName:suite))
        defaults.set(false,forKey:"autoReconnect")
        defaults.set(false,forKey:"notifyLow")
        var services=AppServices()
        services.monitor=nil
        services.observeOutputs=nil
        if let volume { services.volume=volume }
        services.discover=discover ?? { [devices] _ in devices }
        services.hasCompetitor={ false }
        services.openAudio={ _ in Issue.record("Unexpected real audio connection") }
        services.closeAudio={ _ in Issue.record("Unexpected real audio disconnect") }
        services.delay={ [retry] _ in await retry.wait() }
        services.makeSession={ [weak self] device,family,_,override,catalog in
            if let connectionError { throw connectionError }
            let radio=AppRadio();self?.radios.append(radio)
            return DeviceSession(transport:radio,name:device.name,catalog:catalog,overrideID:override,family:family)
        }
        configure(&services)
        app=AppModel(catalog:try ModelCatalog(),defaults:defaults,services:services)
        app.candidates=devices;app.selectedID=devices[0].id
    }
    func open() async throws {
        app.connect()
        try await eventually { self.app.ready && self.radios.last?.lastCommand == Command.gestures }
    }
    func cleanup() {
        app.stop();retry.release()
        for radio in radios { radio.delayBattery?.release(); radio.delayNoise?.release() }
        defaults.removePersistentDomain(forName:suite)
    }
}

@Test @MainActor func openingPanelRecoversAnOfflineControlSessionOnceAndHonorsManualDisconnect() async throws {
    let f = try AppFixture()
    defer { f.cleanup() }
    await f.app.panelOpened()
    #expect(f.radios.isEmpty)
    f.app.autoReconnect = true
    await f.app.panelOpened()
    try await eventually { f.app.ready }
    await f.app.panelOpened()
    #expect(f.radios.count == 1)
    f.app.disconnect(audio:false)
    await f.app.panelOpened()
    #expect(!f.app.ready && f.radios.count == 1)
}

@Test @MainActor func oldOperationCannotFinishOrOverwriteNewDeviceOperation() async throws {
    let f=try AppFixture();defer { f.cleanup() };try await f.open()
    let old=Latch(),current=Latch()
    f.app.perform { _ in await old.wait();throw ProtocolError.rejected(1) }
    try await eventually { old.entered }
    f.app.select("fixture-b")
    try await eventually { f.app.ready && f.radios.last?.lastCommand == Command.gestures }
    f.app.perform { _ in await current.wait();return .confirmed }
    try await eventually { current.entered }
    old.release()
    for _ in 0..<30 { await Task.yield() }
    #expect(f.app.operationBusy && f.app.error == nil && f.app.notice == nil)
    current.release();try await eventually { !f.app.operationBusy }
    #expect(f.app.notice != nil)
}

@Test @MainActor func oldRefreshCannotClearNewSessionBusyState() async throws {
    let f=try AppFixture();defer { f.cleanup() };try await f.open()
    let old=Latch(),current=Latch()
    f.radios[0].delayBattery=old
    f.app.performRefresh();try await eventually { old.entered }
    f.app.select("fixture-b")
    try await eventually { f.app.ready && f.radios.last?.lastCommand == Command.gestures }
    f.app.perform { _ in await current.wait();return .confirmed }
    try await eventually { current.entered }
    old.release()
    for _ in 0..<30 { await Task.yield() }
    #expect(f.app.operationBusy)
    current.release();try await eventually { !f.app.operationBusy }
}

@Test @MainActor func lateReconnectCannotReplaceHealthyNewSession() async throws {
    let f=try AppFixture();defer { f.cleanup() };try await f.open();f.app.autoReconnect=true
    // Let the connection task finish initialization before simulating link loss.
    for _ in 0..<30 { await Task.yield() }
    f.radios[0].onEvent?(.closed(nil))
    try await eventually { f.retry.entered }
    try await f.open()
    let count=f.radios.count,identity=f.app.sessionID
    f.retry.release()
    for _ in 0..<30 { await Task.yield() }
    #expect(f.app.ready && f.radios.count == count && f.app.sessionID == identity)
}

@Test @MainActor func sleepWakePreservesManualDisconnectAndInvalidatesEditor() async throws {
    let f=try AppFixture();defer { f.cleanup() };try await f.open()
    let editor=EQEditingContext(app:f.app,entry:CustomEQEntry(name:"Test",frequencies:[100],gains:[0]))
    #expect(editor.isCurrent(in:f.app))
    f.app.disconnect(audio:false);f.app.autoReconnect=true
    f.app.willSleep();f.app.wake()
    for _ in 0..<30 { await Task.yield() }
    #expect(!f.app.ready && f.radios.count == 1 && !f.retry.entered && !editor.isCurrent(in:f.app))
    try await f.open()
    #expect(!editor.isCurrent(in:f.app))
}

@Test @MainActor func automaticWakeReconnectsUsingFreshSession() async throws {
    let f=try AppFixture();defer { f.cleanup() };try await f.open();f.app.autoReconnect=true
    let before=f.app.sessionID
    f.app.willSleep();f.app.wake()
    try await eventually { f.retry.entered };f.retry.release()
    try await eventually { f.app.ready }
    #expect(f.app.sessionID != before && f.radios.count == 2)
}

@Test @MainActor func wakeDiscardsDiscoveryStartedBeforeSleep() async throws {
    let old=Latch(),fresh=Latch()
    let before=DeviceCandidate(id:"before",name:"OPPO Enco Air5 Pro",audioConnected:true,classicAddress:nil,family:.oppo)
    let after=DeviceCandidate(id:"after",name:"OPPO Enco Air5 Pro",audioConnected:true,classicAddress:nil,family:.oppo)
    var scans=0,announced:[String]=[]
    let f=try AppFixture(discover:{ _ in
        scans += 1
        switch scans {
        case 1: await old.wait(); return [before]
        case 2: await fresh.wait(); return [after]
        default: Issue.record("Concurrent callers should share the wake scan"); return []
        }
    })
    defer { f.cleanup();old.release();fresh.release() }
    f.app.onDeviceConnected={ announced.append($0.id) }
    let first=Task { await f.app.rescan() }
    try await eventually { old.entered }
    f.app.willSleep()
    f.app.wake()
    try await eventually { fresh.entered }
    old.release()
    _=await first.value
    #expect(announced.isEmpty && f.app.knownConnectedDevices.isEmpty)

    var joined=false
    let concurrent=Task { joined=true;await f.app.rescan() }
    try await eventually { joined }
    fresh.release()
    await concurrent.value
    #expect(scans == 2 && f.app.selectedID == after.id && announced == [after.id])
}

@Test @MainActor func sleepingAndStoppedAppSkipDiscovery() async throws {
    var scans=0
    let f=try AppFixture(discover:{ _ in scans += 1;return [] })
    defer { f.cleanup() }
    f.app.willSleep()
    await f.app.rescan()
    #expect(scans == 0)
    f.app.wake()
    f.app.stop()
    await f.app.rescan()
    #expect(scans == 0)
}

@Test @MainActor func idleLaunchPanelAndWakeRefreshWithoutAReconnectTimer() async throws {
    var scans=0
    let f=try AppFixture(discover:{ _ in scans += 1; return [] })
    defer { f.cleanup() }
    f.app.autoReconnect=true
    f.app.start()
    try await eventually { scans == 1 && f.app.candidates.isEmpty }

    f.app.interactive=true
    await f.app.panelOpened()
    #expect(scans == 2)
    f.app.interactive=false
    f.app.willSleep()
    f.app.wake()
    try await eventually { scans == 3 }
    for _ in 0..<30 { await Task.yield() }
    #expect(!f.retry.entered && f.radios.isEmpty)
}

@Test @MainActor func connectionBurstAnnouncesBeforeSettlingAndSharesScans() async throws {
    let settle=Latch()
    let headphones=DeviceCandidate(id:"test-audio",name:"Headphones",audioConnected:true,classicAddress:nil,systemAudioOnly:true)
    var devices:[DeviceCandidate]=[], scans=0, connected:[String]=[], disconnected:[String]=[]
    var changed:(() -> Void)?
    let f=try AppFixture(discover:{ _ in scans += 1; return devices },configure:{ services in
        services.observeOutputs={ handler in changed=handler; return {} }
        services.delay={ duration in
            #expect(duration == .milliseconds(300))
            await settle.wait()
        }
    })
    defer { f.cleanup(); settle.release() }
    f.app.onDeviceConnected={ connected.append($0.id) }
    f.app.onDeviceDisconnected={ disconnected.append($0.id) }
    f.app.start()
    try await eventually { scans == 1 }
    let notify=try #require(changed)
    devices=[headphones]
    for _ in 0..<12 { notify() }
    try await eventually { settle.entered }
    #expect(scans == 2 && connected == [headphones.id])
    devices=[]
    for _ in 0..<12 { notify() }
    settle.release()
    try await eventually { settle.entered }
    #expect(scans == 3 && disconnected == [headphones.id])
    settle.release()
    try await eventually { scans == 4 }
    #expect(connected.count == 1 && disconnected.count == 1)
}

@Test @MainActor func connectionEventRechecksAfterAnOlderScanAndLateRoute() async throws {
    let old=Latch(), settle=Latch()
    var scans=0, devices:[DeviceCandidate]=[], connected:[String]=[]
    var changed:(() -> Void)?
    let f=try AppFixture(discover:{ _ in
        scans += 1
        let snapshot=devices
        if scans == 1 { await old.wait() }
        return snapshot
    },configure:{ services in
        services.observeOutputs={ handler in changed=handler; return {} }
        services.delay={ _ in await settle.wait() }
    })
    defer { f.cleanup(); old.release(); settle.release() }
    f.app.onDeviceConnected={ connected.append($0.id) }
    f.app.start()
    try await eventually { old.entered }
    let notify=try #require(changed)
    notify()
    old.release()
    try await eventually { settle.entered }
    #expect(scans == 2 && connected.isEmpty)
    devices=[DeviceCandidate(id:"late-output",name:"Speakers",audioConnected:true,classicAddress:nil,systemAudioOnly:true)]
    settle.release()
    try await eventually { connected.count == 1 }
    #expect(scans == 3 && connected == ["late-output"])
}

@Test @MainActor func storedCrossFamilyOverrideShowsWarningAndDoesNotRouteConnection() async throws {
    let f=try AppFixture();defer { f.cleanup() }
    f.defaults.set("huawei:FreeBudsPro3",forKey:"model.fixture-a")
    #expect(f.app.overrideID == nil && f.app.overrideWarning != nil && f.app.connectionFamily == .oppo)
    #expect(f.app.overrideModels.allSatisfy { $0.family == .oppo })
    try await f.open()
    #expect(f.app.session?.model?.family == .oppo)
    f.app.overrideID="06EC10"
    try await eventually { f.app.ready && f.app.session?.model?.id == "06EC10" }
    #expect(f.app.overrideWarning == nil)
    f.app.overrideID="huawei:FreeBudsPro3"
    #expect(f.app.overrideID == "06EC10" && f.app.error != nil)
}

@Test @MainActor func personalizedBuds4ProShowsItsModelAndKeepsTheBluetoothTitle() throws {
    let f=try AppFixture(); defer { f.cleanup() }
    let name="テストの Buds4 Pro"
    f.app.candidates=[DeviceCandidate(id:"fixture-a",name:name,audioConnected:true,classicAddress:nil,
                                      family:.samsung,controlServiceUUID:SamsungProfile.service)]
    #expect(f.app.title == name)
    #expect(f.app.model?.id == SamsungProfile.buds4Pro.modelID)
}

@Test @MainActor func systemOnlyHeadphonesAnnounceBothEdgesWithoutStartingAProtocolSession() async throws {
    func device(_ name:String, connected:Bool) -> DeviceCandidate {
        DeviceCandidate(id:"audio-fixture",name:name,audioConnected:connected,classicAddress:nil,systemAudioOnly:true)
    }
    var devices=[device("My headphones",connected:true)], connected:[String]=[], disconnected:[String]=[]
    let f=try AppFixture(discover:{ _ in devices }); defer { f.cleanup() }
    f.app.onDeviceConnected={ connected.append($0.name) }; f.app.onDeviceDisconnected={ disconnected.append($0.name) }
    await f.app.rescan(); f.app.connect()
    #expect(f.app.title == "My headphones" && f.app.bluetoothConnected && f.app.connectionFamily == nil && f.app.error == nil)
    devices=[device("Galaxy Buds4 Pro",connected:true)]
    await f.app.rescan(); await f.app.rescan()
    #expect(f.app.title == "Galaxy Buds4 Pro" && f.app.model == nil && connected == ["My headphones"])
    devices=[]; await f.app.rescan(); await f.app.rescan()
    #expect(disconnected == ["Galaxy Buds4 Pro"])
    devices=[device("Evening",connected:true)]; await f.app.rescan(); f.app.willSleep()
    #expect(connected == ["My headphones","Evening"] && disconnected.count == 1 && f.radios.isEmpty)
}

@Test @MainActor func discoveryPrefersConnectedControlsAndKeepsAnExplicitAudioSelection() async throws {
    let audio=DeviceCandidate(id:"audio",name:"My speaker",audioConnected:true,classicAddress:nil,systemAudioOnly:true)
    let supported=DeviceCandidate(id:"buds",name:"Galaxy Buds4 Pro",audioConnected:true,classicAddress:nil,family:.samsung)
    let f=try AppFixture(discover:{ _ in [audio,supported] }); defer { f.cleanup() }
    await f.app.rescan()
    #expect(f.app.selectedID == supported.id)
    f.app.select(audio.id); await f.app.rescan()
    #expect(f.app.selectedID == audio.id && f.radios.isEmpty)
}

@Test(arguments:[false,true]) @MainActor
func panelShowsBluetoothLinkColorWithoutAControlSession(dark:Bool) async throws {
    let fixture = try AppFixture()
    defer { fixture.cleanup() }
    fixture.app.appearance = dark ? "dark" : "light"
    func device(connected:Bool) -> DeviceCandidate {
        DeviceCandidate(id:"fixture-a",name:"通勤耳机",audioConnected:connected,classicAddress:nil,systemAudioOnly:true)
    }
    fixture.app.candidates = [device(connected:false)]
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:360,height:240),styleMask:.borderless,backing:.buffered,defer:false)
    window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
    window.isReleasedWhenClosed = false
    window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
    var measuredHeight:CGFloat = 0
    let panel = PanelView(app:fixture.app,onHeightChange:{ measuredHeight = $0 })
    let host = NSHostingView(rootView:panel.background(Color(nsColor:.windowBackgroundColor)))
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil); window.contentView = nil }
    var previousHeight:CGFloat = 0
    for connected in [false,true,false] {
        fixture.app.candidates = [device(connected:connected)]
        // The connected panel adds the system volume row.
        try await eventually { measuredHeight > 0 && measuredHeight != previousHeight }
        previousHeight = measuredHeight
        window.setContentSize(NSSize(width:360,height:measuredHeight))
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:bitmap)
        // Only the Bluetooth button in the rightmost 60 points carries a status color.
        var blue = 0, yellow = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in (bitmap.pixelsWide*5/6)..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
                if c.blueComponent - c.redComponent > 0.3 && c.blueComponent - c.greenComponent > 0.15 { blue += 1 }
                if c.redComponent - c.blueComponent > 0.35 && c.greenComponent - c.blueComponent > 0.25 { yellow += 1 }
            }
        }
        let expectedInk = connected ? blue : yellow
        let otherInk = connected ? yellow : blue
        #expect(expectedInk > 12)
        #expect(otherInk == 0)
        if let output = ProcessInfo.processInfo.environment["HEYBUDS_QA_OUTPUT"] {
            let data = try #require(bitmap.representation(using:.png,properties:[:]))
            let file = "panel-\(dark ? "dark" : "light")-\(connected ? "connected" : "disconnected").png"
            try data.write(to:URL(fileURLWithPath:output,isDirectory:true).appendingPathComponent(file))
        }
    }
}

@Test @MainActor func systemAudioPopupsRenderBothStatesAndObserveVolumeOnlyWhileConnected() async throws {
    let route=BluetoothAudioRoute(uid:"volume-fixture",objectID:12)
    let device=DeviceCandidate(id:"fixture-a",name:"通勤耳机",audioConnected:true,classicAddress:nil,systemAudioOnly:true,audioRoute:route)
    let changes=AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
    var reads=0, value:Float=0.45
    let service=SystemAudio.VolumeService(level:{ requested in
        #expect(requested == route); reads += 1; return .init(value:value,writable:true)
    },set:{ _,_ in Issue.record("Rendering changed the output volume"); return nil },changes:{ _ in
        changes.continuation.yield(()); return changes.stream
    })
    let f=try AppFixture(volume:service); defer { f.cleanup(); changes.continuation.finish() }
    _=NSApplication.shared
    for disconnected in [false,true] {
        f.app.candidates=disconnected ? [] : [device]
        let content=ConnectionTipView(app:f.app,device:device,disconnected:disconnected,onOpen:{},onClose:{})
        let host=NSHostingView(rootView:content.background(Color.white).environment(\.colorScheme,.light))
        let size=ConnectionTipView.size(for:device,disconnected:disconnected)
        let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false; window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
        window.contentView=host; window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView=nil }
        if !disconnected {
            try await eventually { reads == 1 }
            value=0.7; changes.continuation.yield(()); try await eventually { reads == 2 }
        }
        host.layoutSubtreeIfNeeded()
        #expect(abs(host.fittingSize.width-size.width) < 1 && abs(host.fittingSize.height-size.height) < 1)
        if let output=ProcessInfo.processInfo.environment["HEYBUDS_QA_OUTPUT"] {
            let bitmap=try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:bitmap)
            let data=try #require(bitmap.representation(using:.png,properties:[:]))
            let url=URL(fileURLWithPath:output,isDirectory:true).appendingPathComponent(disconnected ? "audio-disconnected.png" : "audio-connected.png")
            try data.write(to:url)
        }
    }
    #expect(reads == 2)
}

@Test @MainActor func activeSystemOutputAnnouncesOnceWhileThePairedConnectionFlagCatchesUp() async throws {
    let address = ["02","00","00","00","00","17"].joined(separator:"-")
    let route = BluetoothAudioRoute(uid:"commute-output",objectID:17)
    let output = SystemAudio.Output(route:route,name:"Audio output",address:SystemAudio.bluetoothAddress(in:address))
    var radioConnected = false, outputs:[SystemAudio.Output] = [], defaultOutput:UInt32? = nil
    let fixture = try AppFixture(discover:{ _ in
        let device = DeviceCandidate(id:address,name:"通勤耳机",audioConnected:radioConnected,classicAddress:address,systemAudioOnly:true)
        return SystemAudio.merge(paired:[device],outputs:outputs,defaultOutput:defaultOutput)
    })
    defer { fixture.cleanup() }
    var connections:[String] = [], disconnections:[String] = []
    fixture.app.onDeviceConnected = { connections.append($0.name) }
    fixture.app.onDeviceDisconnected = { disconnections.append($0.name) }
    await fixture.app.rescan()
    outputs = [output]; defaultOutput = route.objectID
    await fixture.app.rescan()
    #expect(fixture.app.knownConnectedDevices.map(\.id) == [address])
    #expect(fixture.app.candidate?.audioRoute == route)
    #expect(connections == ["通勤耳机"])
    radioConnected = true
    await fixture.app.rescan()
    #expect(connections == ["通勤耳机"] && disconnections.isEmpty)
    radioConnected = false; defaultOutput = 99
    await fixture.app.rescan()
    outputs = []
    await fixture.app.rescan()
    #expect(fixture.app.knownConnectedDevices.isEmpty && disconnections == ["通勤耳机"])
}

@Test @MainActor func aToastWithAnOffscreenMenuBarAnchorAppearsOnTheCurrentScreen() async throws {
    let fixture = try AppFixture()
    defer { fixture.cleanup() }
    let screen = try #require(NSScreen.main)
    let toast = ConnectionToastController()
    defer { toast.dismiss(animated:false,notify:false) }
    let top = try #require(NSScreen.screens.map { $0.frame.maxY }.max())
    let stale = NSRect(x:screen.frame.minX,y:top+1000,width:22,height:22)
    toast.show(app:fixture.app,device:nil,preview:true,anchor:stale,onOpen:{})
    let panel = try #require(NSApplication.shared.windows.first(where:{ $0.title == "HeyBuds · Connection" && $0.isVisible }))
    try await eventually {
        screen.visibleFrame.contains(panel.frame) && abs(panel.frame.maxX - (screen.visibleFrame.maxX-12)) < 2
    }
}

@Test @MainActor func serviceFamilyTakesPrecedenceOverNicknameInDeviceInfo() throws {
    let f=try AppFixture();defer { f.cleanup() }
    f.app.candidates=[DeviceCandidate(id:"fixture-a",name:"FreeBuds Pro 3",audioConnected:true,classicAddress:nil,family:.oppo)]
    #expect(f.app.title == "FreeBuds Pro 3")
    #expect(f.app.connectionFamily == .oppo && f.app.model == nil)
}

@Test @MainActor func connectionFailuresKeepOnlyBoundedRedactedHistory() async throws {
    let detail="headset-fixture-label"
    let error=NSError(domain:"SimulatedBluetooth",code:7,userInfo:[NSLocalizedDescriptionKey:detail])
    let f=try AppFixture(connectionError:error);defer { f.cleanup() }
    for _ in 0..<45 {
        f.app.connect()
        try await eventually { !f.app.connecting }
    }
    let snapshot=f.app.diagnosticSnapshot()
    let history=try #require(snapshot["events"] as? [String])
    #expect(history.count == 80)
    #expect(history.allSatisfy { $0.hasSuffix("connection failed (7)") })
    let json=try JSONSerialization.data(withJSONObject:snapshot)
    #expect(!String(decoding:json,as:UTF8.self).contains(detail))
    #expect(f.app.error?.contains(detail) == true)
}

@Test @MainActor func xiaomiExplicitModelsCannotBeSelectedAsOverridesForAnotherDevice() throws {
    let f=try AppFixture();defer { f.cleanup() }
    f.app.candidates=[DeviceCandidate(id:"fixture-a",name:"Redmi Buds 8 Pro",audioConnected:true,classicAddress:nil,family:.xiaomi)]
    f.defaults.set("xiaomi:basicS",forKey:"model.fixture-a")
    #expect(f.app.modelOverrideAllowed == false && f.app.overrideModels.isEmpty && f.app.overrideID == nil && f.app.overrideWarning == nil)
    #expect(f.app.model?.id == "xiaomi:redmi8pro")
    f.app.candidates=[DeviceCandidate(id:"fixture-a",name:"Redmi Buds legacy",audioConnected:true,classicAddress:nil,family:.xiaomi)]
    #expect(f.app.modelOverrideAllowed == true && f.app.overrideModels.map(\.id) == ["xiaomi:family"])
}

@Test @MainActor func noiseSelectionFollowsReadbackAndIgnoresDuplicateClicks() async throws {
    let f=try AppFixture()
    defer { f.cleanup() }
    try await f.open()
    let radio=try #require(f.radios.first)
    try #require(f.app.state.noise == .off)
    f.app.selectNoise(.off)
    #expect(!f.app.operationBusy)
    let delay=Latch()
    radio.delayNoise=delay
    f.app.selectNoise(.deep)
    f.app.selectNoise(.smart)
    try await eventually { delay.entered }
    #expect(radio.noiseWrites == 1 && f.app.pendingNoise == .deep && f.app.state.noise == .off)
    delay.release()
    try await eventually { !f.app.operationBusy }
    #expect(f.app.state.noise == .off && f.app.error != nil && f.app.pendingNoise == nil)
    radio.delayNoise=nil
    radio.noiseMask=16
    f.app.selectNoise(.deep)
    try await eventually { !f.app.operationBusy }
    #expect(radio.noiseWrites == 2 && f.app.state.noise == .deep && f.app.error == nil)
}

@Test @MainActor func guidedNoiseCheckRequiresTwoManualStatesAndTwoConfirmedWrites() async throws {
    let f = try AppFixture()
    defer { f.cleanup() }
    try await f.open()
    let radio = try #require(f.radios.first)
    let check = NoiseCheck(device: f.devices[0], app: f.app)
    check.test()
    #expect(check.reading == .off && radio.noiseWrites == 0)
    check.recordManualMode()
    radio.noiseMask = 16
    f.app.performRefresh()
    try await eventually { !f.app.operationBusy }
    check.recordManualMode()
    #expect(check.report.targetReading == .off && check.report.originalReading == .deep)
    #expect(check.testTarget == .off && radio.noiseWrites == 0)
    radio.noiseMask = 8
    check.test()
    check.test()
    try await eventually { !f.app.operationBusy }
    #expect(radio.noiseWrites == 1 && check.testTarget == .deep && check.report.stage == .restoreOriginal)
    radio.noiseMask = 16
    check.test()
    try await eventually { !f.app.operationBusy }
    #expect(check.report.stage == .verified && check.reading == .deep && radio.noiseWrites == 2)
    check.test()
    #expect(check.testTarget == nil && !f.app.operationBusy)
}

@Test @MainActor func guidedNoiseCheckDoesNotTreatAnAckOrUnchangedModeAsSuccess() async throws {
    let f = try AppFixture()
    defer { f.cleanup() }
    try await f.open()
    let radio = try #require(f.radios.first)
    let stuck = NoiseCheck(device: f.devices[0], app: f.app)
    stuck.recordManualMode()
    stuck.recordManualMode()
    stuck.test()
    #expect(stuck.report.stage == .unmatched && radio.noiseWrites == 0)
    let check = NoiseCheck(device: f.devices[0], app: f.app)
    check.recordManualMode()
    radio.noiseMask = 16
    f.app.performRefresh()
    try await eventually { !f.app.operationBusy }
    check.recordManualMode()
    check.test()
    try await eventually { !f.app.operationBusy }
    #expect(check.report.stage == .changeFailed && check.testTarget == nil && radio.noiseWrites == 1)
}

@Test @MainActor func guidedNoiseCheckIsBoundToTheOriginalSession() async throws {
    let f = try AppFixture()
    defer { f.cleanup() }
    try await f.open()
    let radio = try #require(f.radios.first)
    let check = NoiseCheck(device: f.devices[0], app: f.app)
    check.recordManualMode()
    radio.noiseMask = 16
    f.app.performRefresh()
    try await eventually { !f.app.operationBusy }
    check.recordManualMode()
    try #require(check.testTarget == .off)
    f.app.select(f.devices[1].id)
    try await eventually { f.app.ready }
    check.test()
    #expect(!check.current && check.reading == nil && check.testTarget == nil)
    #expect(f.radios.allSatisfy { $0.noiseWrites == 0 })
}

@Test @MainActor func unchangedReportsDoNotRedrawMenuOrRepeatConnectionTips() async throws {
    let f=try AppFixture()
    defer { f.cleanup() }
    try await f.open()
    let radio=try #require(f.radios.first)
    var updates=0, tips=0
    f.app.onStatusChange={ updates += 1 }
    f.app.onDeviceConnected={ _ in tips += 1 }
    func send(_ payload:[UInt8]) throws {
        radio.onEvent?(.data(try OPOFrameCodec.encode(OPOFrame(command:0x0204,payload:payload))))
    }
    #expect(f.app.batteryDisplay.menuText == "70%")
    for _ in 0..<10 {
        try send([1,1,1,70])
        try send([3,1,1,16,0])
    }
    #expect(updates == 0 && tips == 0 && f.app.state.noise == .deep)
    try send([1,1,2,0])
    #expect(updates == 1 && tips == 0 && f.app.batteryDisplay.menuText == "70% 0%")
    f.app.disconnect(audio:false)
    #expect(f.app.batteryDisplay.menuText.isEmpty && f.app.batteryDisplay.nextExpiry == nil)
}

@Test @MainActor func modelChoicesOnlyDisambiguateDuplicateNames() throws {
    let f=try AppFixture()
    defer { f.cleanup() }
    let choices=f.app.modelChoices
    #expect(choices.map(\.value) == f.app.overrideModels.map(\.id))
    #expect(Set(choices.map(\.title)).count == choices.count)
    #expect(choices.first { $0.value == "060414" }?.title == "OnePlus Buds · 060414")
    #expect(choices.first { $0.value == "06C410" }?.title == "OPPO Enco Air5 Pro")
}

@Test @MainActor func selectingTheSameModelPreservesTheControlSession() async throws {
    let f=try AppFixture()
    defer { f.cleanup() }
    f.app.overrideID="06C410"
    try await f.open()
    let session=f.app.sessionID
    f.app.overrideID="06C410"
    #expect(f.app.ready && f.app.sessionID == session && f.radios.count == 1)
}

@Test @MainActor func transientScanDoesNotCloseControlsAndHidingDoesNotDisconnectAudio() async throws {
    var inventory:[DeviceCandidate]=[]
    let f=try AppFixture(discover:{ _ in inventory })
    defer { f.cleanup() }
    try await f.open()
    let first=f.devices[0], second=f.devices[1]
    let session=f.app.sessionID
    await f.app.rescan()
    #expect(f.radios[0].active && f.app.ready)
    inventory=f.devices
    await f.app.rescan()
    #expect(f.app.sessionID == session && f.app.selectedID == first.id)
    var events:[String]=[]
    f.app.onDeviceConnected={ events.append($0.id) }
    f.app.onDeviceDisconnected={ events.append($0.id) }
    f.app.setManualVisibility(first.id,visible:false)
    #expect(!f.radios[0].active && !f.app.ready)
    #expect(f.app.selectedID == second.id)
    f.app.select(first.id)
    #expect(f.app.selectedID == second.id)
    f.app.autoReconnect=true
    await f.app.panelOpened()
    try await eventually { f.app.ready }
    f.app.resetManualVisibility()
    #expect(events.isEmpty)
    #expect(f.app.selectedID == second.id)
}

@Test @MainActor func busyPhoneGuidanceRequiresAnExplicitChannelTimeout() {
    let text=AppModel.connectionFailureMessage(kind:"RFCOMM",error:TransportFailure.timedOut)
    #expect(text.contains("手机") || text.contains("phone"))
    let generic=TransportFailure.unavailable("Control service connection timed out")
    #expect(AppModel.connectionFailureMessage(kind:"RFCOMM",error:generic) == "RFCOMM: "+generic.localizedDescription)
}

// Reproduce #7: the control channel is healthy but spatial audio stays off.
@MainActor private final class RedmiSpatialRadio:EarbudTransport {
    var onEvent:((TransportEvent)->Void)?
    let label="RFCOMM"
    var codec=XiaomiFrameCodec()
    var opens=0,closes=0,writes=0
    func open() async throws { opens += 1 }
    func close() { closes += 1 }
    func send(_ bytes:Data) async throws {
        for frame in codec.feed(bytes) where frame.isRequest {
            let reply:XiaomiFrame
            switch frame.opcode {
            case 2:reply=frame.reply([5,3,0x27,0x17,0x50,0xE3,5,1,0x12,0x37,0x12,0x37,4,7,90,90,50])
            case 0xF3 where frame.payload == [0,30]:reply=frame.reply([3,0,30,2])
            case 0xF2 where frame.payload == [3,0,29,3]:writes += 1;reply=frame.reply()
            default:reply=frame.reply(status:9)
            }
            onEvent?(.data(try XiaomiFrameCodec.encode(reply)))
        }
    }
}

@Test @MainActor func redmiSpatialMismatchCannotDisconnectOrAutomaticallyRetryAudio() async throws {
    let device=DeviceCandidate(id:"fixture-a",name:"REDMI Buds 8 Pro",audioConnected:true,
                               classicAddress:"fixture-address",family:.xiaomi)
    let radio=RedmiSpatialRadio()
    var audioCloses=0
    let fixture=try AppFixture(discover:{ _ in [device] },configure:{ services in
        services.makeSession={ _,_,_,_,catalog in
            DeviceSession(transport:radio,name:device.name,catalog:catalog,family:.xiaomi)
        }
        services.closeAudio={ _ in audioCloses += 1 }
    })
    defer { fixture.cleanup() }
    let app=try #require(fixture.app)
    app.autoReconnect=true
    await app.panelOpened()
    try await eventually { app.ready && app.state.spatial == 0 }
    let closes=radio.closes
    app.perform { try await $0.setSpatial(1) }
    try await eventually { !app.operationBusy }
    await app.panelOpened()
    #expect(app.error != nil && app.ready && app.state.spatial == 0)
    #expect(radio.writes == 1 && radio.opens == 1 && radio.closes == closes && audioCloses == 0)
    #expect(!fixture.retry.entered)
    app.disconnect(audio:true)
    try await eventually { audioCloses == 1 }
    await app.panelOpened()
    #expect(!app.ready && !app.connecting && radio.opens == 1)
    app.connect()
    try await eventually { app.ready && app.state.spatial == 0 }
    #expect(radio.opens == 2 && audioCloses == 1)
    let history=try #require(app.diagnosticSnapshot()["events"] as? [String])
    #expect(history.filter { $0.hasPrefix("Redmi spatial requested 1, enabled false") }.count == 3)
    #expect(history.filter { $0.hasPrefix("Redmi control start") || $0.hasPrefix("Audio disconnect") } == [
        "Redmi control start, panelOpen, audio connected true",
        "Audio disconnect requested from Bluetooth button",
        "Redmi control start, action, audio connected true"
    ])
    #expect(!history.joined().contains("fixture-address"))
}

@Test @MainActor func stalledRedmiControlRetryPreservesAudioAndWaitsForUserOrNewLink() async throws {
    var connected = true
    var changes: (() -> Void)?
    var actions: [String] = []
    var scans = 0
    let fixture = try AppFixture(discover: { _ in
        scans += 1
        return [DeviceCandidate(id: "fixture-a", name: "REDMI Buds 8 Pro", audioConnected: connected,
                                classicAddress: "fixture-address", family: .xiaomi)]
    }, configure: { services in
        services.observeOutputs = { changes = $0; return {} }
        services.delay = { duration in
            if duration != .milliseconds(300) { Issue.record("Automatic retry while stalled") }
        }
        services.closeAudio = { _ in actions.append("disconnect") }
        services.openAudio = { _ in actions.append("connect") }
        services.makeSession = { _, _, kind, _, _ in
            actions.append(kind)
            throw TransportFailure.rfcommStalled(status: 29)
        }
    })
    defer { fixture.cleanup() }
    let app = try #require(fixture.app)
    app.autoReconnect = true
    app.start()
    try await eventually { app.controlReconnectRequired }
    #expect(app.bluetoothConnected && !app.ready && app.error != nil)
    let count = scans
    changes?()
    try await eventually { scans >= count + 2 }
    await app.panelOpened()
    #expect(actions == ["RFCOMM"])
    app.connect()
    app.connect()
    try await eventually { app.controlReconnectRequired && actions.count > 1 }
    #expect(actions == ["RFCOMM", "RFCOMM"])
    connected = false
    await app.rescan()
    #expect(!app.controlReconnectRequired && app.error == nil)
    connected = true
    await app.panelOpened()
    try await eventually { app.controlReconnectRequired }
    #expect(actions == ["RFCOMM", "RFCOMM", "RFCOMM"])
}

@Test @MainActor func redmiManualConnectionStartsDiscoveryWithoutBlockingOnAudio() async throws {
    let device = DeviceCandidate(id: "fixture-a", name: "My headphones", audioConnected: false,
                                 classicAddress: "fixture-address", family: .xiaomi, protocolName: "REDMI Buds 8 Pro")
    var requests: [String] = []
    let fixture = try AppFixture(discover: { _ in [device] }, configure: { services in
        services.makeSession = { _, _, kind, _, _ in
            requests.append(kind)
            throw TransportFailure.rfcommStalled(status: nil)
        }
    })
    defer { fixture.cleanup() }
    await fixture.app.rescan()
    fixture.app.connect()
    try await eventually { fixture.app.controlReconnectRequired }
    #expect(requests == ["RFCOMM"])
    #expect(!fixture.app.ready && !fixture.app.connecting)
}

@MainActor @Test func helperBuiltInDualAndTransparencyRequireFreshRoundTrips() async throws {
    let f = try AppFixture()
    let directory = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { f.cleanup(); try? FileManager.default.removeItem(at: directory) }
    let device = DeviceCandidate(id:"a",name:"OPPO Enco Air5 Pro",audioConnected:true,
                                 classicAddress:String(repeating:"62",count:6),family:.oppo)
    let radio = AppRadio()
    radio.dual = 1
    var services = AppServices()
    services.hasLegacyController = { false }
    services.hasCompetitor = { false }
    services.discover = { _ in [device] }
    services.monitor = nil
    services.observeOutputs = nil
    services.makeSession = { item,family,_,_,catalog in
        DeviceSession(transport:radio,name:item.name,catalog:catalog,family:family)
    }
    func make() -> AppModel {
        AppModel(catalog:f.app.catalog,defaults:f.defaults,services:services,role:.helper,sharedDirectory:directory)
    }
    let app = make()
    defer { app.stop() }
    _ = await app.rescan()
    let flow = SetupFlow(app:app)
    flow.start()
    try await eventually { app.ready && radio.lastCommand == Command.gestures }
    #expect(app.builtInDual == true && radio.dualWrites == 0)
    app.checkDual(from: true, restoring: true) { #expect(!$0) }
    #expect(!app.operationBusy && radio.dualWrites == 0)
    app.checkDual(from: true, restoring: false) { #expect($0) }
    try await eventually { !app.operationBusy }
    #expect(radio.dual == 0 && app.pendingRestorations == [.dual])
    #expect(app.setupResults.results["multipoint"] == "stopped")
    app.checkDual(from: false, restoring: true) { #expect($0) }
    try await eventually { !app.operationBusy }
    #expect(radio.dualWrites == 2 && radio.dual == 1 && app.pendingRestorations.isEmpty)
    #expect(app.setupResults.results["multipoint"] == "passed")
    let check = NoiseCheck(device: device, app: app, first: .off, second: .transparency)
    check.recordManualMode()
    radio.noiseMask = 4
    app.performRefresh()
    try await eventually { !app.operationBusy }
    check.recordManualMode()
    #expect(check.testTarget == .off)
    radio.noiseMask = 8
    check.test()
    try await eventually { !app.operationBusy }
    #expect(check.testTarget == .transparency && app.pendingRestorations == [.listening])
    radio.noiseMask = 4
    check.test()
    try await eventually { !app.operationBusy }
    #expect(check.report.stage == .verified && app.pendingRestorations.isEmpty)
    #expect(app.setupResults.results == ["connection":"passed", "multipoint":"passed", "off":"passed", "transparency":"passed"])
    flow.stop()
}

@MainActor @Test func helperNoiseRecoverySurvivesStopSleepAndRestartWithoutWriting() async throws {
    let f = try AppFixture()
    let directory = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { f.cleanup(); try? FileManager.default.removeItem(at: directory) }
    let device = DeviceCandidate(id:"a",name:"OPPO Enco Air5 Pro",audioConnected:true,
                                 classicAddress:String(repeating:"62",count:6),family:.oppo)
    let radio = AppRadio()
    var services = AppServices()
    services.hasLegacyController = { false }
    services.hasCompetitor = { false }
    services.discover = { _ in [device] }
    services.monitor = nil
    services.observeOutputs = nil
    services.makeSession = { item,family,_,_,catalog in
        DeviceSession(transport:radio,name:item.name,catalog:catalog,family:family)
    }
    func make() -> AppModel {
        AppModel(catalog:f.app.catalog,defaults:f.defaults,services:services,role:.helper,sharedDirectory:directory)
    }
    let app = make()
    defer { app.stop() }
    _ = await app.rescan()
    let flow = SetupFlow(app:app)
    flow.start()
    try await eventually { app.ready && radio.lastCommand == Command.gestures }
    let check = NoiseCheck(device:device,app:app)
    check.recordManualMode()
    radio.noiseMask = 16
    app.performRefresh()
    try await eventually { !app.operationBusy }
    check.recordManualMode()
    radio.noiseMask = 8
    check.test()
    try await eventually { !app.operationBusy }
    #expect(check.report.stage == .restoreOriginal && app.pendingRestorations == [.listening])
    flow.stop()
    #expect(flow.warning != nil)
    app.willSleep()
    app.stop()
    let revived = make()
    defer { revived.stop() }
    _ = await revived.rescan()
    #expect(revived.pendingRestorations == [.listening])
    #expect(await revived.beginSetup(device))
    revived.acknowledgeRecovery(.listening,device:device)
    #expect(revived.pendingRestorations.isEmpty && radio.noiseWrites == 1)
}

@MainActor @Test func setupHandoffNeverTransfersSuspendedConnectionToNewSelection() async throws {
    let f = try AppFixture()
    let directory = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { f.cleanup(); try? FileManager.default.removeItem(at:directory) }
    let first = DeviceCandidate(id:"a",name:"OPPO Enco Air5 Pro",audioConnected:true,
                                classicAddress:String(repeating:"63",count:6),family:.oppo)
    let other = DeviceCandidate(id:"b",name:first.name,audioConnected:true,
                                classicAddress:String(repeating:"64",count:6),family:.oppo)
    var devices = [first]
    var opened = [String]()
    var services = AppServices()
    services.hasCompetitor = { false }
    services.discover = { _ in devices }
    services.monitor = nil
    services.observeOutputs = nil
    services.makeSession = { item,family,_,_,catalog in
        opened.append(item.id)
        return DeviceSession(transport:AppRadio(),name:item.name,catalog:catalog,family:family)
    }
    let menu = AppModel(catalog:f.app.catalog,defaults:f.defaults,services:services,sharedDirectory:directory)
    defer { menu.stop() }
    _ = await menu.rescan()
    menu.connect()
    try await eventually { menu.ready }
    #expect(!menu.autoReconnect)
    var setup = SessionLease(.setup,directory:directory)
    try #require(setup != nil)
    menu.updateHandoff()
    #expect(menu.pausedForSetup && !menu.ready)
    devices = [other]
    _ = await menu.rescan()
    #expect(menu.selectedID == other.id)
    setup = nil
    menu.updateHandoff()
    _ = await menu.rescan()
    try await Task.sleep(for:.milliseconds(50))
    #expect(!menu.pausedForSetup && !menu.ready && opened == [first.id])
}

@MainActor @Test func helperUsesMainVisibilityPreferencesOnEveryScan() async throws {
    let f = try AppFixture()
    let suite = UUID().uuidString
    let shared = try #require(UserDefaults(suiteName:suite))
    defer { f.cleanup(); shared.removePersistentDomain(forName:suite) }
    let visible = f.devices[0]
    var hidden = f.devices[1]
    hidden.visibility = .unknown
    var services = AppServices()
    services.discover = { _ in [visible,hidden] }
    services.monitor = nil
    services.observeOutputs = nil
    shared.set([visible.id],forKey:"manualExclude")
    shared.set([hidden.id],forKey:"manualInclude")
    let helper = AppModel(catalog:f.app.catalog,defaults:f.defaults,services:services,role:.helper,profileDefaults:shared)
    defer { helper.stop() }
    _ = await helper.rescan()
    #expect(helper.candidates.map(\.id) == [hidden.id])
    #expect(helper.candidate?.automaticallyVisible == false)
    shared.removeObject(forKey:"manualExclude")
    shared.removeObject(forKey:"manualInclude")
    _ = await helper.rescan()
    #expect(helper.candidates.map(\.id) == [visible.id])
}
