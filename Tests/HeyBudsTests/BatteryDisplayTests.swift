@testable import HeyBudsKit
import Foundation
import Testing
import HeyBudsProtocol
@testable import HeyBuds

@Test func batteryExpiryDistinguishesZeroUnknownAndMissingCase() {
    let now=Date()
    var state=DeviceState()
    state.batteries=[.left:.init(percent:0,updatedAt:now),.right:.init(percent:85,updatedAt:now.addingTimeInterval(-120)),
                     .enclosure:.init(percent:90,charging:true,updatedAt:now.addingTimeInterval(-90))]
    let snapshot=BatteryDisplay(model:nil,state:state,now:now)
    #expect(snapshot.menuText == "0% 90%" && snapshot.hasEarbudReading)
    #expect(snapshot.items.map { $0.reading?.percent } == [0,nil,90])
    #expect(snapshot.nextExpiry == now.addingTimeInterval(30))
    let partial=BatteryDisplay(model:nil,state:state,now:now.addingTimeInterval(30))
    #expect(partial.compactItems.map(\.id) == [.left,.right])
    #expect(partial.items.count == 3 && partial.menuText == "0%")
    let expired=BatteryDisplay(model:nil,state:state,now:now.addingTimeInterval(120))
    #expect(expired.nextExpiry == nil && !expired.hasEarbudReading && expired.menuText.isEmpty)
}

@Test func batteryLayoutAndAlertsMatchActualDeviceParts() throws {
    let catalog=try ModelCatalog()
    let headset=try #require(catalog.model(id:"bose:qc45"))
    let buds=try #require(catalog.model(id:"bose:qc-ultra-earbuds-2"))
    var state=DeviceState()
    state.batteries=[.left:.init(percent:75),.enclosure:.init(percent:30)]
    state.unassignedBatteries=[1:.init(percent:12),2:.init(percent:15)]
    let single=BatteryDisplay(model:headset,state:state)
    #expect(single.items.map(\.id) == [.headphones] && single.menuText == "75%")
    let dual=BatteryDisplay(model:buds,state:state)
    #expect(dual.items.map(\.id) == [.earbud(1),.earbud(2),.enclosure])
    #expect(dual.menuText == "12% 15% 30%" && dual.hasEarbudReading)
    #expect(dual.accessibilityValue.contains("12%") && dual.accessibilityValue.contains("30%"))
    var alerts=LowBatteryAlerts()
    for i in 1...2 {
        let slot=BatteryDisplay.Part.earbud(UInt8(i))
        let level=try #require(state.unassignedBatteries[UInt8(i)])
        #expect(alerts.notificationID(device:"fixture",slot:slot,reading:level,threshold:20) != nil)
        #expect(alerts.notificationID(device:"fixture",slot:slot,reading:level,threshold:20) == nil)
    }
}

@Test func noiseChoicesKeepOnlySupportedTargetsAcrossCatalog() throws {
    let catalog=try ModelCatalog()
    for model in catalog.models {
        let options=model.noiseOptions
        let choices=NoiseChoice.choices(for:options,selection:nil)
        #expect(choices.map(\.id) == [NoiseMode.off,.anc,.transparency,.adaptive,.talkThru].filter { g in options.contains { $0.mode.group == g } })
        for choice in choices {
            #expect(options.contains { $0.mode == choice.target })
            #expect(choice.levels.isEmpty || (choice.id == .anc && choice.levels.count > 1))
        }
        if options.contains(where:{ $0.mode == .smart }) {
            #expect(choices.first { $0.id == .anc }?.target == .smart)
        }
        for level in options {
            let selected=NoiseChoice.choices(for:options,selection:level.mode)
            #expect(selected.first { $0.id == level.mode.group }?.target == level.mode)
        }
    }
}

@Test func systemBatteryPanelDoesNotInventPositionsOrReuseMissingValues() throws {
    let now = Date()
    let earbuds = try SystemBatteryProfile(data: Data(#"{"model":"Example Buds 3","battery":["left","right"]}"#.utf8))
    let main = try SystemBatteryProfile(data: Data(#"{"model":"Example Headset","battery":["main"]}"#.utf8))
    let separate = SystemBatterySnapshot(batteries: [
        .left: .init(percent: 0, updatedAt: now),
        .right: .init(percent: 75, updatedAt: now.addingTimeInterval(-120)),
        .enclosure: .init(percent: 40, updatedAt: now)
    ], aggregate: false)
    let aggregate = SystemBatterySnapshot(batteries: [.left: .init(percent: 25, updatedAt: now)], aggregate: true)
    let first = BatteryDisplay(profile: earbuds, snapshot: separate, now: now)
    #expect(first.items.map(\.id) == [.left] && first.menuText == "0%")
    #expect(BatteryDisplay(profile: main, snapshot: aggregate, now: now).items.map(\.id) == [.headphones])
    #expect(BatteryDisplay(profile: earbuds, snapshot: aggregate, now: now).items.isEmpty)
    #expect(BatteryDisplay(profile: main, snapshot: separate, now: now).items.isEmpty)
    #expect(BatteryDisplay(profile: earbuds, snapshot: .init(batteries: [:], aggregate: false)).items.isEmpty)
}

@MainActor @Test func readOnlyNoiseRowRequiresObservedNonLocalStatus() throws {
    let cmf = DeviceModel.readOnly(name:"CMF Buds Pro 2 (B195)",family:.nothing)
    var state = DeviceState()
    state.noise = .off
    #expect(PanelView.readOnlyNoise(model:cmf,state:state,local:false) == nil)
    state.observedQueries.insert(Command.noise)
    #expect(PanelView.readOnlyNoise(model:cmf,state:state,local:false) == .off)
    #expect(PanelView.readOnlyNoise(model:cmf,state:state,local:true) == nil)
    let regular = try #require(ModelCatalog().model(id:"samsung:buds4-pro"))
    #expect(PanelView.readOnlyNoise(model:regular,state:state,local:false) == nil)
    state.noise = nil
    #expect(PanelView.readOnlyNoise(model:cmf,state:state,local:false) == nil)
}
