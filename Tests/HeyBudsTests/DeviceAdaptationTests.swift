// SPDX-License-Identifier: GPL-3.0-or-later
@testable import HeyBudsKit
import Foundation
import Testing
import HeyBudsProtocol
import HeyBudsBluetooth
@testable import HeyBuds

private func audioFixture(_ id: String = "selected", address: String? = String(repeating: "61", count: 6),
                          name: String = "我的私人昵称", connected: Bool = true,
                          system: Bool = true) -> DeviceCandidate {
    DeviceCandidate(id: id, name: name, audioConnected: connected, classicAddress: address,
                    systemAudioOnly: system)
}

@MainActor private func withAudioFixture(_ test: (AppModel, UserDefaults, DeviceCandidate) async throws -> Void) async throws {
    let suite = "HeyBuds-adapt-tests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var services = AppServices()
    services.monitor = nil
    services.observeOutputs = nil
    services.discover = { _ in [] }
    services.openAudio = { _ in Issue.record("Unexpected connection") }
    services.closeAudio = { _ in Issue.record("Unexpected disconnect") }
    services.makeSession = { _,_,_,_,_ in Issue.record("Unexpected control session"); throw ProtocolError.unsupported }
    let app = AppModel(catalog: try ModelCatalog(), defaults: defaults, services: services)
    defer { app.stop() }
    let device = audioFixture()
    app.candidates = [device]
    try await test(app, defaults, device)
}

@MainActor @Test func selfAdaptationNeedsARealDisconnectAndOnlySavesMatchingFieldsLocally() async throws {
    try await withAudioFixture { app, defaults, device in
        var reads = 0
        let wizard = DeviceAdaptation(device: device, app: app) { address in
            #expect(address == device.classicAddress)
            reads += 1
            if reads == 1 {
                return .init(batteries: [.left: .init(percent: 0), .right: .init(percent: 38),
                                          .enclosure: .init(percent: 80)], aggregate: false, firmware: "PRIVATE")
            }
            return .init(batteries: [.left: .init(percent: 2), .right: .init(percent: 35)], aggregate: false)
        }
        #expect(app.canAdapt(device))
        await wizard.measure()
        #expect(wizard.step == .disconnect)
        #expect(wizard.first?.menuText == "0% 38% 80%")
        wizard.save()
        #expect(app.batteryProfile(for: device) == nil)
        await wizard.measure()
        app.candidates = []
        wizard.connectionChanged()
        let other = audioFixture("other", address: String(repeating: "62", count: 6))
        app.candidates = [other]
        wizard.connectionChanged()
        #expect(wizard.step == .disconnect && reads == 1)
        app.candidates = [audioFixture(connected: false), other]
        wizard.connectionChanged()
        #expect(wizard.step == .reconnect)
        app.candidates = [other, device]
        wizard.connectionChanged()
        #expect(wizard.step == .secondRead)
        await wizard.measure()
        #expect(wizard.step == .review)
        #expect(wizard.second?.menuText == "2% 35%")
        #expect(wizard.profile?.battery == [.left, .right])
        #expect(app.batteryProfile(for: device) == nil)
        wizard.save()
        #expect(wizard.step == .saved)
        #expect(wizard.resultForThisRun == "passed")
        #expect(!app.canAdapt(device))
        #expect(app.batteryProfile(for: device)?.battery == [.left, .right])
        #expect(app.batteryProfile(for: other) == nil)
        #expect(app.batteryProfile(for: audioFixture(system: false)) == nil)
        let restored = LocalBatteryProfiles(defaults: defaults)
        let renamed = audioFixture(address: Array(repeating: "61", count: 6).joined(separator: "-"), name: "Renamed")
        #expect(restored.profile(for: renamed)?.battery == [.left, .right])
        let prefs = String(describing: defaults.object(forKey: "localBatteryParts.v1"))
        #expect(!prefs.contains(device.name) && !prefs.contains(device.classicAddress!) && !prefs.contains("PRIVATE"))
        let manage = DeviceAdaptation(device: device, app: app)
        #expect(manage.step == .saved && manage.resultForThisRun == nil)
        manage.remove()
        #expect(LocalBatteryProfiles(defaults: defaults).profile(for: device) == nil)
        #expect(app.canAdapt(device))
    }
}

@MainActor @Test func selfAdaptationRejectsMismatchedIdentityAndStaleOrUnavailableData() async throws {
    try await withAudioFixture { app, _, device in
        let noIdentity = audioFixture(address: nil)
        let unpaired = DeviceAdaptation(device: noIdentity, app: app)
        #expect(unpaired.step == .unavailable && unpaired.resultForThisRun == "failed")
        let nonAudio = DeviceCandidate(id: "ignored", name: "Not audio", audioConnected: true,
                                       classicAddress: device.classicAddress, systemAudioOnly: true, visibility: .nonAudio)
        #expect(!app.canAdapt(nonAudio))
        #expect(!app.canAdapt(audioFixture(system: false)))
        #expect(!app.canAdapt(audioFixture(connected: false)))
        for readings: [BatterySlot: BatteryReading] in [[:], [.enclosure: .init(percent: 65)],
            [.left: .init(percent: 0, updatedAt: Date().addingTimeInterval(-121))], [.right: .init(percent: 101)]] {
            let wizard = DeviceAdaptation(device: device, app: app) { _ in
                .init(batteries: readings, aggregate: false)
            }
            await wizard.measure()
            #expect(wizard.step == .unavailable)
            wizard.save()
            #expect(app.batteryProfile(for: device) == nil)
        }
        for replacement in [audioFixture(connected: false), audioFixture(name: "Another"),
                            audioFixture(address: String(repeating: "62", count: 6)), audioFixture(system: false)] {
            app.candidates = [device]
            let wizard = DeviceAdaptation(device: device, app: app) { _ in
                app.candidates = [replacement]
                return .init(batteries: [.left: .init(percent: 80)], aggregate: true)
            }
            await wizard.measure()
            #expect(wizard.step == .failed)
            #expect(wizard.resultForThisRun == "failed")
        }
    }
}

@MainActor @Test func selfAdaptationRejectsAggregateDriftAndAChangedDeviceBeforeConfirmation() async throws {
    try await withAudioFixture { app, _, device in
        for aggregate in [false, true] {
            var first = true
            let wizard = DeviceAdaptation(device: device, app: app) { _ in
                defer { first = false }
                return .init(batteries: [.left: .init(percent: 70)], aggregate: first || aggregate)
            }
            await wizard.measure()
            app.candidates = [audioFixture(connected: false)]
            wizard.connectionChanged()
            app.candidates = [device]
            wizard.connectionChanged()
            await wizard.measure()
            if !aggregate {
                #expect(wizard.resultForThisRun == "failed")
                #expect(wizard.step == .unavailable)
                wizard.restart()
                #expect(wizard.step == .firstRead && wizard.first == nil && wizard.resultForThisRun == "stopped")
            } else {
                #expect(wizard.step == .review && wizard.profile?.battery == [.main])
                app.candidates = [audioFixture(name: "Changed")]
                wizard.save()
                #expect(wizard.step == .failed)
            }
            #expect(app.batteryProfile(for: device) == nil)
        }
    }
}

@MainActor @Test func systemOnlyModeCanShareObservationsButCannotGainANCWrites() async throws {
    try await withAudioFixture { app, _, device in
        app.selectedID = device.id
        let check = NoiseCheck(device: device, app: app)
        check.recordManualMode()
        check.recordManualMode()
        check.test()
        #expect(check.report.stage == .unmatched && check.reading == nil)
        #expect(!check.canRefresh && check.testTarget == nil && !app.operationBusy)
        #expect(app.setupResults.results["anc"] == nil)
        let draft = try #require(SetupFeedback(product: "heybuds", version: "2.0", model: device.name,
                                               firmware: nil, results: app.setupResults.results))
        let text = String(decoding: try draft.encoded(), as: UTF8.self)
        #expect(!text.contains(device.name) && !text.contains(device.classicAddress!))
    }
}

@Test func deviceFeedbackUsesOnlyPublicFieldsAndEncodesGitHubDraft() throws {
    for bad in ["", "speaker", "Headphones", "a@b.com", "serial123456789", "Device.local",
                String(repeating: "a1", count: 6), Array(repeating: "ab", count: 6).joined(separator: "-"),
                "Buds\nprivate", "Headset&labels=admin", "[Link](https://example.org)"] {
        let safe = try #require(SetupFeedback(product: "heybuds", version: "2.0", model: bad,
                                              firmware: "1.2.3", results: ["connection": "stopped"]))
        #expect(safe.model == "Generic Bluetooth Headphones" && safe.firmware == nil)
    }
    for outcome in ["passed", "failed", "skipped", "stopped"] {
        let draft = try #require(SetupFeedback(product: "heybuds", version: "2.0", model: "EarFun Air Pro 4+",
                                               firmware: nil, results: ["connection": "passed", "battery": outcome]))
        let link = try draft.draft(publicIssue: true)
        let url = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false))
        #expect(url.scheme == "https" && url.host == "github.com")
        #expect(url.path == "/abaichuan1017/HeyBuds/issues/new")
        #expect(url.queryItems?.map(\.name) == ["title","body"])
        #expect(url.queryItems?.first?.value == "[HeyBuds] EarFun Air Pro 4+")
        #expect(url.percentEncodedQuery?.contains("%2B") == true)
        let text = String(decoding: try draft.encoded(), as: UTF8.self)
        #expect(url.queryItems?.last?.value?.contains(text) == true)
        #expect(text.contains(AppIdentity.version) && !text.contains("%"))
        #expect(link.absoluteString.utf8.count < 1800)
    }
}
