@testable import HeyBudsKit
import AppKit
import Testing
import HeyBudsBluetooth
@testable import HeyBuds

private func soundDevice(_ id:String, _ name:String="Earbuds") -> DeviceCandidate {
    DeviceCandidate(id:id,name:name,audioConnected:true,classicAddress:nil,systemAudioOnly:true)
}
@Test func connectionRefreshesAndControlRetriesDoNotRepeatAnnouncements() {
    var presence=ConnectionPresence()
    let a=soundDevice("earbuds-a")
    #expect(presence.update([]).added.isEmpty)
    #expect(presence.update([a]).added == [a])
    for _ in 0..<10 { #expect(presence.update([a]).added.isEmpty) }
    #expect(presence.update([]).removed == [a])
    #expect(presence.update([a]).added == [a])
}
@Test func secondDeviceAndDisconnectHaveSeparatePresence() {
    var presence=ConnectionPresence()
    let a=soundDevice("a","Desk"), b=soundDevice("b","Desk"), renamed=soundDevice("a","Evening")
    _=presence.update([a])
    #expect(presence.update([a,b]).added == [b])
    let rename=presence.update([renamed,b])
    #expect(rename.added.isEmpty && rename.removed.isEmpty)
    #expect(presence.update([b]).removed == [renamed])
    #expect(presence.update([b]).removed.isEmpty)
}
@Test func hiddenMenuItemCanAlwaysBeRevealedByExplicitAccess() {
    #expect(!ConnectionPresence.showsStatusItem(background:true,hasConnection:false,explicitAccess:false))
    #expect(ConnectionPresence.showsStatusItem(background:true,hasConnection:false,explicitAccess:true))
    #expect(ConnectionPresence.showsStatusItem(background:true,hasConnection:true,explicitAccess:false))
    #expect(ConnectionPresence.showsStatusItem(background:false,hasConnection:false,explicitAccess:false))
}
@Test func systemVolumeMatchesTheBluetoothEndpointAcrossRenamesAndDuplicateNames() throws {
    // Synthetic address components stay separate from real device identifiers.
    let a=["02","00","00","00","00","01"], b=["02","00","00","00","00","02"]
    func device(_ parts:[String], name:String,connected:Bool=true) -> DeviceCandidate {
        let address=parts.joined(separator:"-")
        return DeviceCandidate(id:address,name:name,audioConnected:connected,classicAddress:address,systemAudioOnly:true)
    }
    func output(_ parts:[String],_ suffix:String,_ id:UInt32) -> SystemAudio.Output {
        let uid=parts.joined(separator:":")+suffix
        return .init(route:.init(uid:uid,objectID:id),name:"Headphones",address:SystemAudio.bluetoothAddress(in:uid))
    }
    let first=output(a,":output",11), alternate=output(a,":handsfree",12), second=output(b,"",21)
    let paired=[device(a,name:"My train"),device(b,name:"My train")]
    let devices=SystemAudio.merge(paired:paired,outputs:[second,alternate,first],defaultOutput:11)
    #expect(devices.map(\.audioRoute) == [first.route,second.route])
    #expect(devices.map(\.name) == ["My train","My train"])
    #expect(SystemAudio.merge(paired:paired,outputs:[second,alternate,first],defaultOutput:21)[0].audioRoute == nil)
    let inactive=SystemAudio.merge(paired:[device(a,name:"Renamed",connected:false)],outputs:[first],defaultOutput:21)
    #expect(inactive.count == 1 && !inactive[0].audioConnected && inactive[0].audioRoute == nil)
    let le=SystemAudio.Output(route:.init(uid:"opaque-fixture",objectID:42),name:"Headphones",address:nil)
    let standalone=try #require(SystemAudio.merge(paired:[],outputs:[le],defaultOutput:nil).first)
    #expect(standalone.systemAudioOnly && standalone.audioConnected && standalone.name == "Headphones" && standalone.audioRoute == le.route)
    #expect(SystemAudio.bluetoothAddress(in:"prefix"+a.joined()) == nil)
}

@Test func systemVolumeWritesOnlyToTheRequestedLiveOutputAndReturnsItsReadback() {
    let target=BluetoothAudioRoute(uid:"audio-a",objectID:4)
    var uid=target.uid, writable=true, volume:Float=0.25, writes=0
    func endpoint(_ id:UInt32) -> SystemAudio.VolumeEndpoint? {
        guard id == target.objectID else { return nil }
        return .init(uid:uid,level:.init(value:volume,writable:writable)) { request in
            writes += 1; volume=(request*10).rounded()/10
        }
    }
    #expect(SystemAudio.set(0.64,on:target,resolve:endpoint)?.value == 0.6 && writes == 1)
    writable=false
    #expect(SystemAudio.set(1,on:target,resolve:endpoint)?.value == 0.6 && writes == 1)
    writable=true; uid="replacement-output"
    #expect(SystemAudio.set(1,on:target,resolve:endpoint) == nil)
    uid=target.uid
    #expect(SystemAudio.set(.nan,on:target,resolve:endpoint) == nil && writes == 1)
}

@Test func statusItemMustBeAtTheTopOfItsOwnDisplay() {
    let primary = NSRect(x: 0, y: 0, width: 1470, height: 956)
    let upperLeft = NSRect(x: -1440, y: 240, width: 1440, height: 900)
    let below = NSRect(x: 0, y: -900, width: 1600, height: 900)
    func valid(_ x: CGFloat, _ y: CGFloat, on display: NSRect) -> Bool {
        MenuBarAnchor.isPositioned(NSRect(x: x, y: y, width: 37, height: 28), on: display, thickness: 28)
    }
    // These two temporary positions were observed while the status window was already visible.
    #expect(!valid(0, -13.5, on: primary))
    #expect(!valid(0, 3, on: primary))
    #expect(valid(916, 926, on: primary))
    #expect(valid(916, 956, on: primary))
    #expect(!valid(916, 990, on: primary))
    #expect(valid(-320, 1112, on: upperLeft))
    #expect(!valid(916, 1112, on: upperLeft))
    #expect(!valid(-320, 926, on: primary))
    #expect(!valid(0, -13.5, on: below))
    #expect(!valid(0, 3, on: below))
    #expect(valid(1200, -28, on: below))
    #expect(!valid(1200, -28, on: primary))
    #expect(!valid(.infinity, 926, on: primary))
    #expect(!valid(916, .nan, on: primary))
    #expect(!MenuBarAnchor.isPositioned(.zero, on: primary, thickness: 28))
    #expect(!MenuBarAnchor.isPositioned(primary, on: primary, thickness: 28))
}

@MainActor @Test func readyMenuPresentsOnceWithoutDelay() async {
    var delays = 0, attempts = 0
    let shown = await MenuBarAnchor.presentWhenReady(delay: { _ in delays += 1 }) {
        attempts += 1
        return true
    }
    #expect(shown && delays == 0 && attempts == 1)
}

@MainActor @Test func menuWaitsForValidCoordinatesAndAnActualPresentation() async {
    let screen = NSRect(x: 0, y: 0, width: 1470, height: 956)
    var attempts = 0, presentations = 0, waited = Duration.zero
    let shown = await MenuBarAnchor.presentWhenReady(delay: { waited += $0 }) {
        attempts += 1
        let y: CGFloat = attempts < 3 ? 3 : 926
        let button = NSRect(x: 916, y: y, width: 37, height: 28)
        guard MenuBarAnchor.isPositioned(button, on: screen, thickness: 28) else { return false }
        presentations += 1
        return presentations == 2
    }
    #expect(shown && attempts == 4 && presentations == 2)
    #expect(waited > .zero && waited < .seconds(1))
}

@MainActor @Test func pendingMenuStopsOnTimeoutOrCancellation() async {
    var attempts = 0, waited = Duration.zero
    let shown = await MenuBarAnchor.presentWhenReady(delay: { waited += $0 }) {
        attempts += 1
        return false
    }
    #expect(!shown && attempts > 1 && attempts < 12)
    #expect(waited >= .milliseconds(500) && waited < .seconds(2))

    var interrupted = 0
    let result = await MenuBarAnchor.presentWhenReady(delay: { _ in throw CancellationError() }) {
        interrupted += 1
        return false
    }
    #expect(!result && interrupted == 1)

    let cancelled = Task { @MainActor in
        await MenuBarAnchor.presentWhenReady {
            interrupted += 1
            return true
        }
    }
    cancelled.cancel()
    let opened = await cancelled.value
    #expect(!opened && interrupted == 1)
}

@Test func menuChecksTheActualPopoverAgainstTheCurrentButtonAndDisplay() {
    let button = NSObject(), window = NSObject()
    func anchor(_ x: CGFloat, _ y: CGFloat, _ display: NSRect) -> MenuBarAnchor.Position {
        .init(buttonID: ObjectIdentifier(button), windowID: ObjectIdentifier(window),
              frame: NSRect(x: x, y: y, width: 35, height: 30), display: display)
    }
    let primary = NSRect(x: 0, y: 0, width: 1024, height: 768)
    let main = anchor(765, 738, primary)
    let normal = NSRect(x: 589, y: 509, width: 386, height: 233)
    #expect(main.isAligned(with: normal))
    // WindowServer had y=539 and y=543 on the 768-point desktop.
    for y in [-4, -8] {
        #expect(!main.isAligned(with: NSRect(x: 0, y: y, width: 386, height: 233)))
    }
    #expect(!main.isAligned(with: normal.offsetBy(dx: -500, dy: 0)))
    #expect(!main.isAligned(with: .zero))
    let left = anchor(-259, 938, primary.offsetBy(dx: -1024, dy: 200))
    #expect(left.isAligned(with: normal.offsetBy(dx: -1024, dy: 200)))
    #expect(!left.isAligned(with: normal))
    let below = anchor(765, -30, primary.offsetBy(dx: 0, dy: -768))
    #expect(below.isAligned(with: normal.offsetBy(dx: 0, dy: -768)))
    #expect(!main.isAligned(with: normal.offsetBy(dx: 0, dy: -768)))
    let hidden = anchor(976, 768, primary)
    #expect(hidden.isAligned(with: NSRect(x: 636, y: 450, width: 386, height: 300)))
}

@MainActor @Test func menuClickOpensImmediatelyButReopenMustSurviveAChangeOfHost() async {
    let first = NSObject(), replacement = NSObject(), button = NSObject(), secondButton = NSObject()
    func sample(_ view: NSObject, _ window: NSObject, _ x: CGFloat) -> MenuBarAnchor.Position {
        .init(buttonID: ObjectIdentifier(view), windowID: ObjectIdentifier(window),
              frame: NSRect(x: x, y: 738, width: 35, height: 30),
              display: NSRect(x: 0, y: 0, width: 1024, height: 768))
    }
    let initial = sample(button, first, 765)
    let moved = sample(secondButton, replacement, 768)
    var clicks = 0, delays = 0, presentations = 0
    let clicked = await MenuBarAnchor.presentWhenStable(fromClick: true, delay: { _ in delays += 1 }, position: {
        clicks += 1
        return initial
    }) { presentations += 1; return true }
    #expect(clicked && clicks == 1 && delays == 0 && presentations == 1)

    var positions: [MenuBarAnchor.Position?] = [
        initial, sample(button, replacement, 765), // new host
        sample(button, replacement, 765), sample(secondButton, replacement, 765), // new button
        sample(secondButton, replacement, 765), moved, // same host but moved
        moved, nil, // temporarily unavailable
        moved, moved
    ]
    let reopened = await MenuBarAnchor.presentWhenStable(fromClick: false, delay: { _ in }, position: {
        positions.isEmpty ? nil : positions.removeFirst()
    }) { presentations += 1; return true }
    #expect(reopened && positions.isEmpty && presentations == 2)
}

@MainActor @Test func finalMenuRetryCanStillConfirmTheButtonAndBeCancelled() async {
    let button = NSObject(), window = NSObject()
    let anchor = MenuBarAnchor.Position(buttonID: ObjectIdentifier(button), windowID: ObjectIdentifier(window),
        frame: NSRect(x: 765, y: 738, width: 35, height: 30),
        display: NSRect(x: 0, y: 0, width: 1024, height: 768))
    for cancel in [false, true] {
        var elapsed = Duration.zero, presentations = 0
        let shown = await MenuBarAnchor.presentWhenStable(fromClick: false, delay: { duration in
            if cancel && elapsed >= .milliseconds(1500) { throw CancellationError() }
            elapsed += duration
        }, position: {
            elapsed >= .milliseconds(1500) ? anchor : nil
        }) { presentations += 1; return true }
        #expect(shown == !cancel)
        #expect(presentations == (cancel ? 0 : 1))
        #expect(elapsed >= .milliseconds(1500) && elapsed < .milliseconds(1600))
    }
}

@Test func statusHostCanBeInsetByOneMeasuredMenuBar() {
    let display = NSRect(x: 0, y: 0, width: 1470, height: 956)
    let button = NSRect(x: 915, y: 892, width: 33, height: 29)
    let host = NSRect(x: 915, y: 890, width: 33, height: 33)
    func adjusted(_ b: NSRect, _ h: NSRect, _ top: CGFloat = 923) -> NSRect? {
        MenuBarAnchor.unclampedFrame(b, host: h, on: display, visibleTop: top, thickness: 32)
    }
    #expect(adjusted(button, host) == button.offsetBy(dx: 0, dy: 33))
    let external = NSRect(x: -88, y: 956, width: 1920, height: 1080)
    let fractional = NSRect(x: 1277, y: 1976.5, width: 33.5, height: 29)
    let remote = NSRect(x: 1277, y: 1976, width: 33, height: 30)
    #expect(MenuBarAnchor.unclampedFrame(fractional, host: remote, on: external,
        visibleTop: 2006, thickness: 22) == fractional.offsetBy(dx: 0, dy: 30))
    // The app's enclosure icon is shorter than the generic test symbol.
    let small = NSRect(x: 1276, y: 1978, width: 34, height: 27)
    let enclosureHost = NSRect(x: 1276, y: 1976, width: 34, height: 30)
    #expect(MenuBarAnchor.unclampedFrame(small, host: enclosureHost, on: external,
        visibleTop: 2006, thickness: 22) == small.offsetBy(dx: 0, dy: 30))
    #expect(adjusted(button, host, 956) == nil)
    #expect(adjusted(button, host.offsetBy(dx: 0, dy: 4)) == nil)
    #expect(adjusted(button.offsetBy(dx: -100, dy: 0), host) == nil)
    #expect(adjusted(button, host.offsetBy(dx: 0, dy: -33)) == nil)
    #expect(adjusted(button, .zero) == nil)
    #expect(adjusted(fractional, remote, 2006) == nil)
    let startup = NSRect(x: 0, y: -14.5, width: 33, height: 29)
    #expect(adjusted(startup, NSRect(x: 0, y: 0, width: 33, height: 0)) == nil)
    #expect(adjusted(button.offsetBy(dx: -1024, dy: 0), host.offsetBy(dx: -1024, dy: 0)) == nil)
}
