import Foundation
import AppKit
import SwiftUI
import Testing
import HeyBudsBluetooth
import HeyBudsProtocol
@testable import HeyBudsKit
@testable import HeyBuds

@Test @MainActor func healthDefaultOffDetachesAndIsolatesDevicesAndCallbacks() throws {
    let suite = "health.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let user = DeviceCandidate(id: "one", name: "First", audioConnected: true, classicAddress: nil,
                               audioRoute: .init(uid: "earbuds", objectID: 1))
    let other = DeviceCandidate(id: "two", name: "Second", audioConnected: true, classicAddress: nil,
                                audioRoute: .init(uid: "another", objectID: 2))
    var now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
    var starts = 0, stops = 0
    var callback: ((Bool, Float?) -> Void)?
    let h = HealthCenter(defaults: defaults, now: { now }, observe: { _, update in
        starts += 1
        callback = update
        return { stops += 1 }
    })
    #expect(!h.enabled)
    h.attach(user)
    #expect(starts == 0 && !h.hasRoute)
    h.setEnabled(true)
    h.attach(user)
    h.attach(user)
    #expect(starts == 1 && !h.options.posture && !h.options.breaks && !h.options.highVolume)
    let stale = try #require(callback)
    stale(false, 0.75)
    now.addTimeInterval(120)
    #expect(h.totals(through: now).isEmpty)
    stale(true, 0.25)
    now.addTimeInterval(60)
    stale(true, 0.75)
    now.addTimeInterval(180)
    var state = DeviceState()
    state.placement = [.left: 1, .right: 4]
    h.updateWear(state, t500: false)
    now.addTimeInterval(500)
    #expect(h.listeningSince == nil)
    state.placement[.left] = 3
    h.updateWear(state, t500: false)
    #expect(h.listeningSince == now)
    h.attach(other)
    #expect(starts == 2 && stops == 1 && !h.hasHistory)
    stale(true, 1)
    #expect(h.listeningSince == nil)
    h.update { $0.listening = false }
    #expect(stops == 2)
    h.attach(user)
    let day = try #require(h.totals(through: now).values.first)
    #expect(day.seconds == 240 && day.percentage == 63)
    #expect(starts == 3)
    h.attach(nil)
    #expect(stops == 3)
    h.attach(other)
    #expect(starts == 3 && !h.options.listening)
    h.setEnabled(false)
    #expect(!h.enabled && !h.hasRoute && h.totals(through: now).isEmpty)
    h.setEnabled(true)
    h.attach(user)
    #expect(h.hasHistory && starts == 4)
    h.clearHistory()
    #expect(!h.hasHistory)
    h.setEnabled(false)
    callback?(true, 0.6)
    #expect(stops == 4 && h.listeningSince == nil)
}

@Test func listeningSplitsMidnightAndPrunesOldDays() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let midnight = Date(timeIntervalSince1970: 8640000)
    var history = ListeningHistory()
    history.append(from: midnight.addingTimeInterval(-90), to: midnight.addingTimeInterval(100),
                   volume: nil, calendar: calendar)
    #expect(history.days.count == 2)
    #expect(history.days[midnight]?.seconds == 100 && history.days[midnight]?.percentage == nil)
    #expect(history.days[midnight.addingTimeInterval(-86400)]?.seconds == 90)
    history.prune(now: midnight.addingTimeInterval(6*86400), calendar: calendar)
    #expect(history.days.count == 1)
    history.prune(now: midnight.addingTimeInterval(7*86400), calendar: calendar)
    #expect(history.days.isEmpty)
}

@Test @MainActor func healthPreferencesStayOutOfHelperAndDiagnostics() throws {
    let suite = "health.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let catalog = try ModelCatalog()
    let app = AppModel(catalog: catalog, defaults: defaults)
    app.enableHealth(true)
    #expect(app.health.enabled)
    let helper = AppModel(catalog: catalog, defaults: defaults, role: .helper)
    helper.enableHealth(true)
    #expect(!helper.health.enabled)
    #expect(!app.diagnosticSnapshot().keys.contains { $0.lowercased().contains("health") })
    app.willSleep()
    #expect(!app.health.hasRoute)
    app.stop()
    helper.stop()
    var nav = PanelNavigation()
    nav.open(.settings)
    nav.open(.health)
    nav.back()
    #expect(nav.page == .settings)
}

@Test @MainActor func healthVolumeAlertsAreOptionalAndDoNotRepeatOnShortPauses() throws {
    let suite = "health.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let device = DeviceCandidate(id: "one", name: "Earbuds", audioConnected: true, classicAddress: nil,
                                 audioRoute: .init(uid: "test", objectID: 1))
    var now = Date()
    var callback: ((Bool, Float?) -> Void)?
    let h = HealthCenter(defaults: defaults, now: { now }, observe: { _, update in callback = update; return {} })
    var reminders = 0
    h.deliver = { _ in reminders += 1 }
    h.setEnabled(true)
    h.attach(device)
    let send = try #require(callback)
    send(true, 1)
    #expect(reminders == 0)
    h.update { $0.highVolume = true }
    send(false, 1)
    send(true, 1)
    #expect(reminders == 1)
    now.addTimeInterval(901)
    send(true, 0.5)
    send(true, 0.9)
    #expect(reminders == 2)
    h.setEnabled(false)
    now.addTimeInterval(901)
    send(true, 0.9)
    #expect(reminders == 2)
}


@Test @MainActor func healthPageFitsTheMenuAndStopsOnSleep() throws {
    _ = NSApplication.shared
    let suite = "health.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var services = AppServices()
    services.monitor = nil
    services.observeOutputs = nil
    var starts = 0, stops = 0
    services.observeListening = { _, update in
        starts += 1
        update(true, 0.32)
        return { stops += 1 }
    }
    let app = AppModel(catalog: try ModelCatalog(), defaults: defaults, services: services)
    defer { app.stop() }
    app.candidates = [.init(id: "test", name: "OnePlus Buds Pro 4",
                            audioConnected: true, classicAddress: nil, systemAudioOnly: true,
                            audioRoute: .init(uid: "test", objectID: 1))]
    app.selectedID = "test"
    let reference = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
    var instant = reference
    var audio: ((Bool, Float?) -> Void)?
    let sample = HealthCenter(defaults: defaults, now: { instant }, observe: { _, update in audio = update; return {} })
    sample.setEnabled(true)
    sample.attach(app.candidate)
    for (index, minutes) in [75, 147, 95, 35, 172, 48, 129].enumerated() {
        instant = reference.addingTimeInterval(Double(index - 6) * 86400)
        audio?(true, 0.32)
        instant.addTimeInterval(Double(minutes) * 60)
        audio?(false, 0.32)
    }
    sample.setEnabled(false)
    #expect(starts == 0)
    app.enableHealth(true)
    app.health.update { $0.breaks = true; $0.highVolume = true }
    #expect(starts == 1 && app.health.listeningSince != nil)
    for dark in [false, true] {
        let view = HealthPage(app: app).frame(width: 328).padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        #expect(size.width == 360 && size.height > 210 && size.height < 620)
    }
    app.willSleep()
    #expect(stops == 1 && !app.health.hasRoute && app.health.listeningSince == nil)
    app.enableHealth(false)
    #expect(stops == 1)
}

@Test @MainActor func healthRouteChangeOnSameHeadphonesRetiresOldCallbacks() throws {
    let suite = "health.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var device = DeviceCandidate(id: "stable", name: "Earbuds", audioConnected: true, classicAddress: nil,
                                 audioRoute: .init(uid: "music", objectID: 4))
    var timestamp = Calendar.current.startOfDay(for: Date()).addingTimeInterval(1800)
    var callbacks = [(Bool, Float?) -> Void]()
    let center = HealthCenter(defaults: defaults, now: { timestamp }, observe: { _, change in
        callbacks.append(change)
        return {}
    })
    center.setEnabled(true)
    center.attach(device)
    center.update { $0.posture = true }
    callbacks[0](true, 0.4)
    timestamp.addTimeInterval(20)
    device.audioRoute = .init(uid: "calls", objectID: 7)
    center.attach(device)
    #expect(center.options.posture)
    #expect(callbacks.count == 2)
    callbacks[0](true, 1)
    #expect(center.listeningSince == nil)
    callbacks[1](true, 0.6)
    timestamp.addTimeInterval(20)
    callbacks[1](false, 0.6)
    let today = try #require(center.totals(through: timestamp).values.first)
    #expect(today.seconds == 40 && today.percentage == 50)
    center.setEnabled(false)
}
