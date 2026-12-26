@testable import HeyBudsKit
import AppKit
import SwiftUI
import Testing
import HeyBudsBluetooth
import HeyBudsProtocol
@testable import HeyBuds

@Test @MainActor func toastQueueAdvancesOnlyAfterThePreviousPanelIsHidden() async throws {
    _ = NSApplication.shared
    let suite = "HeyBuds-toast-tests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName:suite))
    defer { defaults.removePersistentDomain(forName:suite) }
    var services = AppServices()
    services.monitor = nil
    services.observeOutputs = nil
    services.discover = { _ in [] }
    let app = AppModel(catalog:try ModelCatalog(),defaults:defaults,services:services)
    let toast = ConnectionToastController()
    defer { toast.onDismiss=nil; toast.dismiss(animated:false,notify:false); app.stop() }

    func show(_ id:String) {
        let device = DeviceCandidate(id:id,name:"Headphones",audioConnected:false,classicAddress:nil,systemAudioOnly:true)
        toast.show(app:app,device:device,preview:false,disconnected:true,anchor:nil) {
            toast.dismiss(animated:false,notify:false)
        }
    }
    func currentTip() throws -> (NSWindow, ConnectionTipView) {
        let window = try #require(NSApp.windows.first {
            $0.isVisible && ($0.contentView as? NSHostingView<ConnectionTipView>)?.rootView.app === app
        })
        let host = try #require(window.contentView as? NSHostingView<ConnectionTipView>)
        return (window,host.rootView)
    }

    show("first")
    let (panel,first) = try currentTip()
    var completions = 0
    toast.onDismiss = {
        completions += 1
        #expect(!panel.isVisible && !toast.isShown)
        show("second")
    }
    first.onClose()
    first.onClose()
    let deadline = ContinuousClock.now + .seconds(3)
    while completions == 0 && ContinuousClock.now < deadline { try await Task.sleep(for:.milliseconds(10)) }
    try #require(completions == 1 && toast.deviceID == "second")
    let (secondPanel,second) = try currentTip()
    first.onOpen()
    first.onClose()
    #expect(toast.deviceID == "second")

    // Replace a fading panel without advancing the queue a second time.
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        second.onClose()
        #expect(toast.isShown && completions == 1)
    }
    show("replacement")
    second.onOpen()
    try await Task.sleep(for:.milliseconds(350))
    #expect(!secondPanel.isVisible && completions == 1)
    #expect(toast.deviceID == "replacement")
    let (_,replacement) = try currentTip()
    replacement.onOpen()
    #expect(!toast.isShown && completions == 1)
}
