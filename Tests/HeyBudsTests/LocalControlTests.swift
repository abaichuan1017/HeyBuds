// SPDX-License-Identifier: GPL-3.0-or-later
@testable import HeyBudsKit
import Foundation
import Testing
import HeyBudsProtocol
import HeyBudsBluetooth
@testable import HeyBuds

@MainActor final class LearningRadio: EarbudTransport {
    let serviceUUID: String? = LocalService.opo.uuid
    let label = "Test radio"
    var onEvent: ((TransportEvent) -> Void)?
    var mode: UInt16 = 8
    var game: UInt8 = 0
    var wear: UInt8 = 1
    var dual: UInt8?
    var preset: UInt8 = 1
    var scene: UInt8 = 0
    var product: [UInt8] = [1, 2, 3]
    var caps: [UInt8] = [0x91, 5, 2, 0, 0, 0x80]
    var packets: [OPOFrame] = []
    var onWrite: (() -> Void)?
    var ignore = false
    var malformed = false
    var staleNoiseReads = 0
    var pendingNoise: UInt16?
    var dropNoiseRead = false
    var openCount = 0
    var active = false
    var writes: [OPOFrame] { packets.filter { Command.allowedWrites.contains($0.command) } }
    func open() async throws { #expect(!active); active = true; openCount += 1 }
    func close() { active = false }
    func send(_ bytes: Data) async throws {
        guard active else { throw ProtocolError.disconnected }
        var codec = OPOFrameCodec()
        let frame = try #require(codec.feed(bytes).first)
        packets.append(frame)
        if Command.allowedWrites.contains(frame.command) { onWrite?() }
        var payload: [UInt8] = [0]
        switch frame.command {
        case Command.product: payload += product
        case Command.capabilities: payload += caps
        case Command.battery: payload += [3, 1, 51, 2, 0, 3, 0x80|80]
        case Command.noise:
            if dropNoiseRead { return }
            if let pendingNoise {
                if staleNoiseReads > 0 { staleNoiseReads -= 1 }
                else { mode = pendingNoise; self.pendingNoise = nil }
            }
            if !malformed { payload += [1, 1, UInt8(truncatingIfNeeded: mode), UInt8(mode >> 8)] }
        case Command.switches:
            payload += [dual == nil ? 2 : 3, 4, wear, 6, game]
            if let dual { payload += [0x11, dual] }
        case Command.firmware: payload += [1, 49, 46, 51]
        case Command.wear: payload += [2, 1, 4, 2, 1]
        case Command.codec: payload += [2]
        case Command.equalizer: payload += [preset]
        case Command.spatial: payload += [scene]
        case Command.setNoise:
            #expect(frame.payload.starts(with: [1,1]))
            if !ignore {
                guard let entry = LocalService.opoNoise.values.first(where: { $0.write == Array(frame.payload.dropFirst(2)) })
                else { throw ProtocolError.invalidPayload }
                if staleNoiseReads > 0 { pendingNoise = entry.report }
                else { mode = entry.report }
            }
        case Command.setSwitch:
            if !ignore {
                if frame.payload[0] == 4 { wear = frame.payload[1] }
                else if frame.payload[0] == 6 { game = frame.payload[1] }
                else if frame.payload[0] == 0x11, dual != nil { dual = frame.payload[1] }
                else { Issue.record("Unsupported switch") }
            }
        case Command.setEQ: preset = frame.payload[0]
        case Command.setSpatial: scene = frame.payload[0]
        default: Issue.record("Unexpected command")
        }
        onEvent?(.data(try OPOFrameCodec.encode(OPOFrame(command: frame.command | 0x8000, sequence: frame.sequence, payload: payload))))
    }
}

@MainActor private func waitForLocal(_ predicate: () -> Bool) async throws {
    let end = Date().addingTimeInterval(3)
    while !predicate(), Date() < end { try await Task.sleep(for: .milliseconds(3)) }
    try #require(predicate())
}

@MainActor private final class LocalFixture {
    let suite = "local-tests-" + UUID().uuidString
    let defaults: UserDefaults
    var radio = LearningRadio()
    var device: DeviceCandidate
    var devices: [DeviceCandidate]
    var app: AppModel!
    var refreshes = 0
    var legacyRunning = false
    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        var first = DeviceCandidate(id: "selected", name: "Private nickname", audioConnected: true,
                                    classicAddress: String(repeating: "51", count: 6), systemAudioOnly: true)
        first.localServices = [.opo]
        device = first
        devices = [first]
        try recreate()
    }
    func recreate() throws {
        app?.stop()
        app = try makeApp()
        app.candidates = devices
        app.selectedID = device.id
    }
    func makeApp(role: AppModel.Role = .controller, directory: URL? = nil) throws -> AppModel {
        var services = AppServices()
        services.monitor = nil
        services.observeOutputs = nil
        services.hasCompetitor = { false }
        services.hasLegacyController = { [weak self] in self?.legacyRunning ?? false }
        services.discover = { [weak self] _ in self?.devices ?? [] }
        services.makeSession = { _, _, _, _, _ in Issue.record("Unexpected normal session"); throw ProtocolError.unsupported }
        services.openAudio = { _ in Issue.record("Unexpected audio operation") }
        services.closeAudio = { _ in Issue.record("Unexpected audio operation") }
        services.refreshServices = { [weak self] _ in self?.refreshes += 1; return true }
        services.attachedServices = { _ in nil }
        services.makeLocalSession = { [weak self] device, service, profile, catalog in
            let fixture = try #require(self)
            #expect(device.id == fixture.device.id)
            return try DeviceSession(transport: fixture.radio, catalog: catalog, service: service, saved: profile,
                                     peer: service.isBLE ? device.blePeer : nil)
        }
        return AppModel(catalog: try ModelCatalog(), defaults: defaults, services: services, role: role, sharedDirectory: directory)
    }
    func start() async throws -> LocalSession {
        app.learn(.opo, for: device)
        try await waitForLocal { self.app.ready }
        return try #require(app.localSession)
    }
    func act(_ action: AppModel.LearningAction) async throws {
        app.performLearning(action, device: device)
        try await waitForLocal { !self.app.operationBusy }
    }
    func clean() { app.stop(); defaults.removePersistentDomain(forName: suite) }
}

@MainActor @Test func localUnknownToUsableControlsOnRestartWithoutAnyListedModel() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    await f.app.panelOpened()
    #expect(f.radio.openCount == 0 && f.app.model == nil)
    let link = try await f.start()
    #expect(f.app.state.productID == "030201" && f.app.catalog.model(id: "030201") == nil)
    #expect(f.app.state.codec == "AAC" && f.app.state.placement[.left] == 4 && f.app.state.firmware == "1.3")
    #expect(f.app.batteryDisplay.menuText == "51% 0% 80%")
    #expect(link.available == [.listening, .game, .wear, .spatial, .equalizer])
    #expect(f.radio.writes.isEmpty && f.app.features.isEmpty)
    try await f.act(.capture(.listening))
    try await f.act(.capture(.listening))
    #expect(f.app.error != nil && f.radio.writes.isEmpty)
    f.radio.mode = 16
    try await f.act(.capture(.listening))
    #expect(link.trial == .test(.listening, target: .mode(.off), restore: .mode(.deep)))
    try await f.act(.test)
    #expect(f.radio.mode == 8 && link.profile.verified.isEmpty && !f.app.canWrite(Command.setNoise))
    try await f.act(.test)
    #expect(f.radio.mode == 16 && link.trial == .passed(.listening))
    #expect(!f.app.canWrite(Command.setNoise))
    let switches: [LocalControl] = [.wear, .game]
    for key in switches {
        try await f.act(.capture(key))
        try await f.act(.test)
        try await f.act(.test)
        #expect(link.trial == .passed(key))
    }
    for key in [LocalControl.equalizer, .spatial] {
        try await f.act(.capture(key))
        if key == .equalizer { f.radio.preset = 2 } else { f.radio.scene = 1 }
        try await f.act(.capture(key))
        try await f.act(.test)
        try await f.act(.test)
        #expect(link.trial == .passed(key))
    }
    #expect(link.profile.verified.count == 5 && f.app.localProfiles.saved(for: f.device) == nil)
    #expect(f.app.localProfiles.set(link.profile, for: f.device))
    #expect(f.app.localProfiles.saved(for: f.device) == link.profile)
    #expect(!f.app.canWrite(Command.setNoise))
    // Standalone controller operations must not contribute to a Helper report.
    #expect(f.app.setupResults == SetupResults())
    let saved = try #require((f.defaults.dictionary(forKey: "localControls.v1") as? [String: Data])?.values.first)
    let raw = String(decoding: saved, as: UTF8.self)
    #expect(!raw.contains(f.device.name) && !raw.contains(f.device.classicAddress!) && !raw.contains("030201"))
    let total = f.radio.writes.count
    try f.recreate()
    await f.app.panelOpened()
    try await waitForLocal { f.app.ready }
    #expect(f.radio.openCount == 2 && f.radio.writes.count == total)
    #expect(f.app.features.contains(FeatureDefinition("wear",4)))
    #expect(f.app.model?.noiseOptions.map(\.mode) == [.off, .deep])
    #expect(f.app.presets.map(\.id) == [1,2] && f.app.model?.spatialModes == [0,1])
    #expect(f.app.session?.canSetFeature(FeatureDefinition("game",6)) == true)
    #expect(f.app.canWrite(Command.setNoise, reading: Command.noise))
    let game = FeatureDefinition("game", 6)
    var checkedPending = false
    f.radio.onWrite = { [weak app = f.app] in
        checkedPending = true
        #expect(app?.operationBusy == true && app?.localSession?.busy == true)
        #expect(app?.canWrite(Command.setSwitch) == false)
        #expect(app?.session?.canSetFeature(game) == true)
        #expect(app?.session?.canWrite(Command.setEQ) == true && app?.supportsSpatialAudio == true)
    }
    f.app.perform { try await $0.setFeature(game, enabled: true) }
    try await waitForLocal { !f.app.operationBusy }
    f.radio.onWrite = nil
    #expect(checkedPending && f.radio.game == 1)
    #expect(try await f.app.session?.setFeature(game, enabled: false) == .confirmed)
    f.app.selectNoise(.off)
    try await waitForLocal { !f.app.operationBusy }
    #expect(f.radio.mode == 8 && f.app.state.noise == .off)
    let session = try #require(f.app.session)
    #expect(try await session.setFeature(FeatureDefinition("game",6), enabled:true) == .confirmed)
    #expect(try await session.setEQ(1) == .confirmed)
    #expect(try await session.setSpatial(0) == .confirmed)
    #expect(f.radio.game == 1 && f.radio.preset == 1 && f.radio.scene == 0)
    let completed = f.radio.writes.count
    await #expect(throws: ProtocolError.unsupported) { try await session.setNoise(.transparency) }
    await #expect(throws: ProtocolError.unsupported) { try await session.setFeature(FeatureDefinition("voice",9), enabled: true) }
    await #expect(throws: ProtocolError.unsupported) { try await session.setEQ(3) }
    #expect(f.radio.writes.count == completed)
    f.app.removeLocal(f.device)
    #expect(!f.radio.active && LocalProfiles(f.defaults).saved(for: f.device) == nil)
}

@MainActor @Test func localSetupRefusesAckOnlyStaleModeAndMalformedResponses() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let link = try await f.start()
    try await link.capture(.listening)
    f.radio.mode = 16
    try await link.capture(.listening)
    f.radio.mode = 32
    await #expect(throws: ProtocolError.readbackMismatch) { try await link.testNext() }
    #expect(f.radio.writes.isEmpty)
    f.radio.mode = 16; f.radio.ignore = true
    await #expect(throws: ProtocolError.readbackMismatch) { try await link.testNext() }
    #expect(f.radio.writes.count == 1 && link.profile.verified.isEmpty)
    f.radio.ignore = false; f.radio.malformed = true
    await #expect(throws: ProtocolError.invalidPayload) { try await link.testNext() }
    #expect(f.radio.writes.count == 1 && link.profile.verified.isEmpty)
    f.app.disconnect(audio: false)
    #expect(!f.radio.active && f.app.localProfiles.saved(for: f.device) == nil)
}

@MainActor @Test func localProfilesRecheckIdentityCapabilityAndStopOnChangedService() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let original = try await f.start()
    try await original.capture(.game)
    try await original.testNext()
    try await original.testNext()
    #expect(f.app.localProfiles.set(original.profile, for: f.device))
    let other = DeviceCandidate(id: "other", name: f.device.name, audioConnected: true,
                                classicAddress: String(repeating: "52", count: 6), systemAudioOnly: true)
    #expect(f.app.localProfiles.saved(for: other) == nil)
    f.radio.caps[0] &= 0x7F
    try f.recreate()
    await f.app.panelOpened()
    try await waitForLocal { f.app.ready }
    #expect(f.app.session?.gameFeature == nil && f.app.state.switches[6] != nil)
    f.radio.caps[0] |= 0x80
    f.radio.product = [3,2,1]
    try f.recreate()
    await f.app.panelOpened()
    try await waitForLocal { f.app.ready }
    #expect(f.app.localSession?.needsReview == true && f.app.features.isEmpty)
    f.devices[0].localServices = []
    await f.app.rescan()
    #expect(!f.app.ready && !f.radio.active && f.app.applicableProfile(f.devices[0]) == nil)
    f.app.learn(.opo, for: f.device)
    #expect(!f.app.connecting)
    #expect(await f.app.findLocalServices(f.device))
    #expect(f.refreshes == 1 && f.radio.openCount == 3)
}

@MainActor @Test func localBLEReopensOnlyWithMatchingPairedRecordAndBlocksDuplicateNames() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let key = Data(repeating: 0x2C, count: 32).base64EncodedString()
    f.devices[0].localServices = []
    var device = f.devices[0]
    device.addEndpoints(peer: key, services: [.opoBLE, .battery])
    f.app.candidates = [device]
    f.app.learn(.opoBLE, for: device)
    try await waitForLocal { f.app.ready }
    let link = try #require(f.app.localSession)
    try await link.capture(.wear)
    try await link.testNext()
    #expect(!f.app.checkpoint(device))
    #expect(f.app.localProfiles.saved(for: device) == nil)
    await #expect(throws: ProtocolError.unsupported) { try await link.capture(.game) }
    try await link.testNext()
    #expect(f.app.localProfiles.set(link.profile, for: device))
    #expect(f.app.localProfiles.saved(for: device)?.peer == key)
    try f.recreate()
    await f.app.panelOpened()
    try await waitForLocal { f.app.ready }
    #expect(f.radio.openCount == 2 && f.app.features == [.init("wear", 4)])
    #expect(f.app.candidate?.blePeer == key)
    let other = DeviceCandidate(id: "sameName", name: device.name, audioConnected: true,
                                 classicAddress: String(repeating: "62", count: 6), systemAudioOnly: true)
    f.devices.append(other)
    await f.app.rescan()
    #expect(!f.radio.active && !f.app.ready && f.app.candidate?.blePeer == nil)
    f.app.connect()
    #expect(!f.app.connecting && f.radio.openCount == 2)
    var conflicting = f.devices[0]
    conflicting.localServices = [.edifier]
    conflicting.addEndpoints(peer: key, services: [.opoBLE, .battery])
    #expect(conflicting.localServices == [.edifier, .battery])
}

@MainActor @Test func localSetupRejectsUnsafeOrInconsistentSavedSelections() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let invalid: [LocalProfile] = [
        .init(service: .fastPair, signature: "a", verified: [.listening: [.mode(.off), .mode(.anc)]]),
        .init(service: .opo, signature: "a", verified: [.game: [.flag(false)]]),
        .init(service: .opo, signature: "a", verified: [.listening: [.mode(.off), .preset(8)]]),
        .init(service: .opo, signature: "a", verified: [.mute: [.flag(true), .flag(false)]]),
        .init(service: .opoBLE, signature: "a", peer: "invalid"),
        .init(service: .opo, signature: "a", verified: [.game: [.flag(false), .flag(true)], .gameHD: [.flag(false), .flag(true)]])
    ]
    for profile in invalid {
        #expect(!profile.valid)
        f.app.localProfiles.set(profile, for: f.device)
        #expect(f.app.localProfiles.saved(for: f.device) == nil)
    }
    f.devices[0].localServices = []
    await f.app.rescan()
    f.app.learn(.opo, for: f.device)
    #expect(f.radio.openCount == 0 && !f.app.connecting)
}


@MainActor private func withSetupPair(_ test: (LocalFixture, AppModel, SetupFlow, URL) async throws -> Void) async throws {
    let f = try LocalFixture()
    let dir = FileManager.default.temporaryDirectory.appending(path: "HeyBuds-tests-" + UUID().uuidString)
    let menu = try f.makeApp(directory: dir)
    let helper = try f.makeApp(role: .helper, directory: dir)
    let flow = SetupFlow(app: helper)
    defer {
        flow.stop(); menu.stop(); helper.stop()
        f.clean()
        try? FileManager.default.removeItem(at: dir)
    }
    menu.start()
    helper.start()
    try await waitForLocal { menu.candidate != nil && helper.candidate != nil }
    try await test(f, menu, flow, dir)
}

@MainActor @Test func helperHandsOffAndPersistsEachPairOfModesEvenWhenDualTestStops() async throws {
    try await withSetupPair { f, menu, flow, directory in
        f.radio.dual = 1
        let helper = flow.app
        var summaries: [SetupResults] = []
        flow.onFinish = { result, _ in summaries.append(result) }
        @MainActor func act(_ action: AppModel.LearningAction) async throws {
            helper.performLearning(action, device: f.device)
            try await waitForLocal { !helper.operationBusy }
            #expect(helper.error == nil)
        }
        #expect(!f.radio.active && flow.saved == nil)
        flow.start()
        try await waitForLocal { flow.link != nil && menu.pausedForSetup }
        #expect(f.radio.openCount == 1 && f.radio.writes.isEmpty)
        #expect(flow.saved?.verified.isEmpty == true)
        #expect(Array(flow.choices.prefix(2)) == [.listening, .dual])
        #expect(SessionLease(.controller, directory: directory) == nil)
        try await act(.capture(.listening))
        f.radio.mode = 16
        try await act(.capture(.listening))
        try await act(.test)
        #expect(flow.saved?.verified.isEmpty == true && flow.link?.awaitingRestore == true)
        #expect(!flow.canCheckOtherServices)
        flow.retry()
        #expect(!flow.busy && f.refreshes == 0)
        flow.choose(.dual)
        #expect(flow.active == .listening)
        try await act(.test)
        #expect(flow.saved?.verified[.listening] == [.mode(.off), .mode(.deep)])
        flow.choose(.listening)
        try await act(.capture(.listening))
        f.radio.mode = 0x100
        try await act(.capture(.listening))
        try await act(.test)
        try await act(.test)
        flow.choose(flow.next)
        #expect(flow.active == .dual)
        try await act(.capture(.dual))
        try await act(.test)
        #expect(f.radio.dual == 0)
        flow.stop()
        #expect(!helper.ready && flow.warning != nil)
        #expect(summaries.count == 1)
        #expect(summaries.first?.model == "Generic Bluetooth Headphones")
        #expect(summaries.first?.firmware == nil)
        let summary = try #require(summaries.first)
        let feedback = try #require(SetupFeedback(product: "heybuds", version: "2.0", model: summary.model,
                                                  firmware: summary.firmware, results: summary.results))
        let text = String(decoding: try feedback.encoded(), as: UTF8.self)
        let signature = try #require(flow.app.localProfiles.saved(for: f.device)?.signature)
        for value in [f.device.name, f.device.classicAddress!, "030201", signature, "51%"] {
            #expect(!text.contains(value))
        }
        #expect(summaries.first?.results == ["connection": "passed", "anc": "passed", "off": "passed", "transparency": "passed", "multipoint": "stopped"])
        flow.stop()
        #expect(summaries.count == 1)
        try await waitForLocal { !menu.pausedForSetup && menu.ready }
        #expect(f.radio.openCount == 2 && f.radio.writes.count == 5)
        let expected: Set<LocalValue> = [.mode(.off), .mode(.deep), .mode(.transparency)]
        #expect(menu.localProfiles.saved(for: f.device)?.verified == [.listening: expected])
        #expect(menu.model?.noiseOptions.count == 3 && menu.features.isEmpty)
        menu.selectNoise(.off)
        try await waitForLocal { !menu.operationBusy }
        #expect(f.radio.mode == 8)
        // A second run must take control from a *running* menu session, reuse
        // the saved modes and restore the switch before the new checkpoint.
        flow.start()
        try await waitForLocal { menu.pausedForSetup && flow.link != nil }
        #expect(!menu.ready && f.radio.openCount == 3 && f.radio.writes.count == 6)
        flow.choose(.dual)
        try await act(.capture(.dual))
        try await act(.test)
        try await act(.test)
        #expect(f.radio.dual == 0)
        flow.stop()
        try await waitForLocal { menu.ready && !menu.pausedForSetup }
        #expect(summaries.count == 2)
        #expect(summaries.last?.results == ["connection": "passed", "multipoint": "passed"])
        #expect(menu.localProfiles.saved(for: f.device)?.verified[.listening] == expected)
        #expect(menu.features == [FeatureDefinition("dual", 0x11)])
        #expect(menu.session?.canSetFeature(FeatureDefinition("dual", 0x11)) == true)
        #expect(f.radio.writes.count == 8)
        let dual = FeatureDefinition("dual", 0x11)
        for enabled in [true,false] {
            menu.perform { try await $0.setFeature(dual, enabled: enabled) }
            try await waitForLocal { !menu.operationBusy }
            #expect(menu.error == nil && menu.state.switches[0x11] == enabled)
            #expect(f.radio.dual == (enabled ? 1 : 0))
            #expect(f.radio.packets.suffix(3).map(\.command) == [Command.switches,Command.setSwitch,Command.switches])
        }
        #expect(f.radio.writes.count == 10)
        let stored = try Data(contentsOf: directory.appending(path: "localControls.v1.plist"))
        for forbidden in [f.device.name, f.device.classicAddress!, "030201"] {
            #expect(stored.range(of: Data(forbidden.utf8)) == nil)
        }
    }
}

@MainActor @Test func helperComparesTheSelectedModeToANewReadingBeforeTesting() async throws {
    try await withSetupPair { f, _, flow, _ in
        flow.start()
        try await waitForLocal { flow.link != nil }
        let app = flow.app
        @MainActor func record(_ mode: NoiseMode) async throws {
            app.performLearning(.capture(.listening, expectedMode: mode), device: f.device)
            try await waitForLocal { !app.operationBusy }
        }
        #expect(flow.proposedMode == .off)
        try await record(.transparency)
        #expect(app.error != nil && flow.link?.trial == .idle)
        try await record(.off)
        #expect(flow.proposedMode == .anc)
        f.radio.mode = 16
        try await record(.transparency)
        #expect(app.error != nil && flow.link?.trial == .first(.listening, .mode(.off)))
        try await record(.anc)
        #expect(flow.link?.trial == .test(.listening, target: .mode(.off), restore: .mode(.deep)))
        #expect(flow.proposedMode == nil && f.radio.writes.isEmpty)
        #expect(flow.saved?.verified.isEmpty == true)
    }
}

@MainActor @Test func helperNeverCreditsFailedOrInterruptedOperationsAndAllowsSkipping() async throws {
    try await withSetupPair { f, menu, flow, _ in
        f.radio.dual = 0
        flow.start()
        try await waitForLocal { flow.link != nil && menu.pausedForSetup }
        let app = flow.app
        flow.choose(flow.next)
        #expect(flow.active == .dual)
        app.performLearning(.capture(.dual), device: f.device)
        try await waitForLocal { !app.operationBusy }
        f.radio.ignore = true
        app.performLearning(.test, device: f.device)
        try await waitForLocal { !app.operationBusy }
        #expect(app.error != nil && flow.saved?.verified.isEmpty == true)
        #expect(app.setupResults.results == ["connection":"passed", "multipoint":"failed"])
        f.radio.ignore = false
        f.radio.onWrite = { [weak flow] in flow?.stop() }
        app.performLearning(.test, device: f.device)
        try await waitForLocal { flow.device == nil && menu.ready }
        #expect(flow.saved?.verified.isEmpty == true && menu.features.isEmpty && f.radio.writes.count == 2)
        #expect(menu.model?.noiseOptions.isEmpty == true)
    }
}

@MainActor @Test func helperStopWhileDiscoveringCannotStartADeferredConnection() async throws {
    try await withSetupPair { f, menu, flow, directory in
        f.devices[0].localServices = []
        await flow.app.rescan()
        var reports: [SetupResults] = []
        flow.onFinish = { result, _ in reports.append(result) }
        flow.start()
        flow.stop()
        #expect(reports.map(\.results) == [["connection":"stopped"]])
        for _ in 0..<5 { await Task.yield() }
        #expect(!f.radio.active && f.radio.openCount == 0 && flow.app.setupDeviceID == nil)
        #expect(SessionLease(.setup, directory: directory) != nil)
        flow.start()
        try await waitForLocal { !flow.scanning && flow.checked }
        #expect(flow.link == nil && flow.saved == nil && f.radio.writes.isEmpty)
        flow.stop()
        #expect(reports.map(\.results) == [["connection":"stopped"], ["connection":"failed"]])
        try await waitForLocal { !menu.pausedForSetup }
        #expect(SessionLease(.controller, directory: directory) != nil)
    }
}

@MainActor @Test func sharedProfilesRefuseDamagedSnapshotsAndPreservePriorVerifiedChoices() throws {
    let f = try LocalFixture()
    let dir = FileManager.default.temporaryDirectory.appending(path: "HeyBuds-tests-" + UUID().uuidString)
    defer { f.clean(); try? FileManager.default.removeItem(at: dir) }
    let signature = Data(repeating: 7, count: 32).base64EncodedString()
    let profile = LocalProfile(service: .opo, signature: signature, verified: [.game: [.flag(true),.flag(false)]])
    let statusOnly = LocalProfile(service: .opo, signature: signature)
    #expect(profile.includes(statusOnly) && !statusOnly.includes(profile))
    #expect(!profile.includes(LocalProfile(service: .gaia, signature: signature)))
    #expect(LocalProfiles(f.defaults).set(profile, for: f.device))
    let reader = LocalProfiles(f.defaults, directory: dir)
    #expect(reader.saved(for: f.device) == profile)
    let writer = LocalProfiles(f.defaults, directory: dir)
    #expect(writer.set(nil, for: f.device))
    #expect(reader.reload() && reader.saved(for: f.device) == nil)
    let file = dir.appending(path: "localControls.v1.plist")
    let corrupt = Data([1, 2, 3, 4])
    try corrupt.write(to: file)
    #expect(!writer.set(profile, for: f.device))
    #expect(try Data(contentsOf: file) == corrupt)
    #expect(LocalProfiles(f.defaults, directory: dir).saved(for: f.device) == nil)
}

@Test func helperDownloadIsDirectAndDifferentFromTheSignedUpdateArchive() {
    #expect(AppIdentity.helperURL.absoluteString == "https://github.com/HeySound/HeyBuds/releases/download/v\(AppIdentity.version)/HeySoundHelper-arm64.dmg")
    #expect(AppIdentity.projectURL.absoluteString == "https://github.com/HeySound/HeyBuds")
    #expect(AppIdentity.releasesURL.absoluteString == "https://github.com/HeySound/HeyBuds/releases/latest")
    #expect(SetupProduct.heybuds.projectURL == AppIdentity.projectURL)
    #expect(AppIdentity.bundleID != AppIdentity.helperID)
}

@MainActor @Test func setupReminderRecordsOnlyKindsAndNeverDropsOtherDevicesOrEarlierInterruptions() throws {
    let f = try LocalFixture()
    let directory = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { f.clean(); try? FileManager.default.removeItem(at:directory) }
    let a = try #require(f.device.controlKey)
    let b = try #require(DeviceCandidate(id:"other", name:"Other", audioConnected:true,
                                         classicAddress:String(repeating:"65",count:6)).controlKey)
    let first = SetupRecovery(defaults:f.defaults,directory:directory)
    try first.begin(.dual,device:a)
    let file = directory.appending(path:"setupRecovery.v1.plist")
    let raw = try PropertyListDecoder().decode([String:[String]].self,from:Data(contentsOf:file))
    #expect(raw == [a:["dual"]])
    let next = SetupRecovery(defaults:f.defaults,directory:directory)
    try next.begin(.listening,device:b)
    try next.begin(.dual,device:a)
    try next.restored(.dual,device:a)
    #expect(next.pending(a) == [.dual])
    try next.restored(.dual,device:a,manual:true)
    #expect(next.pending(a).isEmpty && next.pending(b) == [.listening])
    try next.begin(.wear,device:b)
    try next.restored(.wear,device:b)
    #expect(next.pending(b) == [.listening])
}

@MainActor @Test func recoveryStorageFailureBlocksTrialBeforeRadioWriteAndKeepsVerifiedProfile() async throws {
    try await withSetupPair { f, _, flow, directory in
        f.radio.dual = 0
        flow.start()
        try await waitForLocal { flow.link != nil }
        let prior = try #require(flow.saved)
        let broken = directory.appending(path:"setupRecovery.v1.plist")
        try Data([0xFF]).write(to:broken)
        flow.app.performLearning(.capture(.dual),device:f.device)
        try await waitForLocal { !flow.app.operationBusy }
        flow.app.performLearning(.test,device:f.device)
        try await waitForLocal { !flow.app.operationBusy }
        #expect(flow.app.error != nil && f.radio.writes.isEmpty)
        #expect(flow.saved == prior)
        #expect(try Data(contentsOf:broken) == Data([0xFF]))
    }
}

@MainActor @Test func helperFallbackKeepsOtherChoicesAndReportsAnEmptyRescan() async throws {
    try await withSetupPair { fixture, _, flow, _ in
        fixture.radio.dual = 1
        flow.start()
        try await waitForLocal { flow.link != nil && !flow.busy }
        flow.choose(.dual)
        try #require(flow.active == .dual)
        let current = try #require(flow.link)
        try await current.capture(.dual)
        #expect(current.trial == .test(.dual, target: .flag(false), restore: .flag(true)))
        fixture.radio.dual = nil
        flow.app.performRefresh()
        try await waitForLocal { !flow.busy }
        #expect(flow.active == .listening && current.trial == .idle)
        await #expect(throws: ProtocolError.unsupported) { try await current.testNext() }
        flow.retry()
        try await waitForLocal { !flow.busy }
        #expect(flow.scanResult != nil && flow.link != nil && fixture.refreshes == 1)
        #expect(fixture.radio.writes.isEmpty)
    }
}

@MainActor @Test func helperStopsWhenAnOlderControllerStartsAndPreservesReadOnlyProgress() async throws {
    try await withSetupPair { fixture, _, flow, directory in
        flow.start()
        try await waitForLocal { flow.link != nil && !flow.busy }
        try #require(flow.saved != nil)
        fixture.legacyRunning = true
        flow.recheckController()
        #expect(flow.device == nil && flow.warning != nil && !flow.app.ready)
        #expect(flow.app.localProfiles.saved(for: fixture.device) != nil && fixture.radio.writes.isEmpty)
        #expect(SessionLease.status(.setup, directory: directory) == .free)
        #expect(!fixture.radio.active)
    }
}

@MainActor @Test func localStrengthsRequireAnotherGroupAndKeepOtherCompletedControls() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    f.radio.mode = 16
    let link = try await f.start()
    try await link.capture(.listening, expectedMode: .anc)
    f.radio.mode = 64
    await #expect(throws: ProtocolError.readbackMismatch) { try await link.capture(.listening, expectedMode: .anc) }
    #expect(link.trial == .first(.listening, .mode(.deep)) && f.radio.writes.isEmpty)
    var old = link.profile
    old.verified = [.listening: [.mode(.deep), .mode(.light)], .dual: [.flag(true), .flag(false)]]
    #expect(!old.valid)
    let restored = try JSONDecoder().decode(LocalProfile.self, from: JSONEncoder().encode(old))
    #expect(restored.valid && restored.verified == [.dual: [.flag(false), .flag(true)]])
    f.radio.mode = 8
    try await link.capture(.listening, expectedMode: .off)
    f.radio.staleNoiseReads = 2
    try await link.testNext()
    #expect(f.radio.writes.count == 1 && link.awaitingRestore && f.radio.mode == 16)
    try await link.testNext()
    #expect(f.radio.writes.count == 2 && link.profile.verified[.listening] == [.mode(.deep), .mode(.off)])
}

@MainActor @Test func localNoiseTimeoutNeverRetriesTheReadOrTheWrite() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let link = try await f.start()
    try await link.capture(.listening)
    f.radio.mode = 16
    try await link.capture(.listening)
    f.radio.onWrite = { [weak radio = f.radio] in radio?.dropNoiseRead = true }
    await #expect(throws: ProtocolError.timeout(Command.noise)) { try await link.testNext() }
    #expect(f.radio.writes.count == 1 && link.profile.verified.isEmpty)
    #expect(f.radio.packets.suffix(2).map(\.command) == [Command.setNoise,Command.noise])
}

@MainActor @Test func helperKeepsPendingRestoreWhenTheControlTemporarilyDisappears() async throws {
    try await withSetupPair { fixture, _, flow, _ in
        fixture.radio.dual = 1
        flow.start()
        try await waitForLocal { flow.link != nil && !flow.busy }
        let link = try #require(flow.link)
        flow.choose(.dual)
        @MainActor func step(_ action: AppModel.LearningAction) async throws {
            flow.app.performLearning(action, device: fixture.device)
            try await waitForLocal { !flow.busy }
        }
        try await step(.capture(.dual))
        try await step(.test)
        try #require(link.awaitingRestore && fixture.radio.dual == 0)
        fixture.radio.dual = nil
        flow.app.performRefresh()
        try await waitForLocal { !flow.busy }
        #expect(link.awaitingRestore && flow.active == .dual && flow.app.pendingRestorations == [.dual])
        #expect(link.profile.verified[.dual] == nil)
        flow.choose(.listening)
        #expect(flow.active == .dual && fixture.radio.writes.count == 1)
        fixture.radio.dual = 0
        flow.app.performRefresh()
        try await waitForLocal { !flow.busy }
        try await step(.test)
        #expect(fixture.radio.dual == 1 && fixture.radio.writes.count == 2)
        #expect(flow.saved?.verified[.dual] == [.flag(false), .flag(true)])
        #expect(flow.app.pendingRestorations.isEmpty)
    }
}

@MainActor @Test func helperKeepsExplicitSelectionUntilUserChangesIt() async throws {
    try await withSetupPair { f, _, flow, _ in
        let app = flow.app
        var other = DeviceCandidate(id: "other", name: f.device.name, audioConnected: false,
                                    classicAddress: String(repeating: "52", count: 6), systemAudioOnly: true)
        f.devices = [f.device, other]
        await app.rescan()
        app.select(other.id)
        await app.rescan()
        #expect(app.candidate?.id == other.id && !app.bluetoothConnected)
        f.devices = [f.device]
        await app.rescan()
        #expect(app.helperSelectionMissing && app.candidate == nil)
        flow.start()
        #expect(flow.device == nil)
        other.audioConnected = true
        f.devices.append(other)
        await app.rescan()
        #expect(!app.helperSelectionMissing && app.candidate?.id == other.id)
        app.select(f.device.id)
        f.devices = [other]
        await app.rescan()
        #expect(app.helperSelectionMissing && app.selectedID == f.device.id)
        app.select(other.id)
        #expect(app.candidate?.id == other.id && !f.radio.active)
    }
}

@MainActor @Test func helperAudioOnlyIdentityDoesNotTakeOverAndCanRefresh() async throws {
    try await withSetupPair { f, menu, flow, directory in
        let audio = DeviceCandidate(id: "output", name: f.device.name, audioConnected: true,
                                    classicAddress: nil, systemAudioOnly: true)
        f.devices = [audio]
        await flow.app.rescan()
        flow.app.select(audio.id)
        #expect(flow.identityWarning != nil)
        flow.start()
        #expect(flow.device == nil)
        #expect(await flow.app.beginSetup(audio) == false)
        #expect(!menu.pausedForSetup && !f.radio.active && f.refreshes == 0)
        #expect(SessionLease.status(.setup, directory: directory) == .free)
        #expect(flow.app.setupResults.model == "Generic Bluetooth Headphones")
        #expect(flow.app.setupResults.results == ["connection":"stopped"])
        f.devices = [f.device]
        await flow.app.rescan()
        #expect(flow.app.helperSelectionMissing)
        flow.app.select(f.device.id)
        #expect(flow.identityWarning == nil)
        flow.start()
        try await waitForLocal { flow.link != nil }
        #expect(f.radio.writes.isEmpty)
    }
}

@MainActor @Test func helperChecksOtherServicesWhileControlsAvailableWithoutSwitching() async throws {
    try await withSetupPair { f, _, flow, _ in
        flow.start()
        try await waitForLocal { flow.link != nil && !flow.busy }
        let saved = try #require(flow.saved)
        try #require(flow.active != nil && flow.canCheckOtherServices)
        f.devices[0].localServices = [.opo, .fastPair]
        flow.retry()
        #expect(!flow.canCheckOtherServices)
        try await waitForLocal { !flow.busy }
        #expect(flow.current?.localServices.contains(.fastPair) == true && flow.scanResult != nil)
        #expect(flow.link?.service == .opo && flow.saved == saved && f.refreshes == 1)
        f.devices[0].localServices = [.fastPair]
        flow.retry()
        try await waitForLocal { !flow.busy }
        #expect(flow.link == nil && flow.saved == saved && flow.app.error != nil)
        #expect(f.radio.openCount == 1 && f.radio.writes.isEmpty)
    }
}

@MainActor @Test func helperBatteryAllowsOnlyMatchingHiddenDisconnectAndVisibleReconnect() async throws {
    try await withSetupPair { f, _, flow, _ in
        var paired = f.device
        paired.visibility = .unknown
        paired.audioRoute = .init(uid: "test", objectID: 1)
        f.devices = [paired]
        let app = flow.app
        await app.rescan()
        let wizard = DeviceAdaptation(device: paired, app: app) { _ in
            .init(batteries: [.left: .init(percent: 52)], aggregate: false)
        }
        await wizard.measure()
        try #require(wizard.step == .disconnect)
        var hidden = paired
        hidden.audioRoute = nil
        f.devices = [hidden]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .disconnect && app.candidates.isEmpty)
        hidden.audioConnected = false
        f.devices = [hidden]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .reconnect)
        hidden.audioConnected = true
        f.devices = [hidden]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .reconnect)
        f.devices = [paired]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .secondRead)
        await wizard.measure()
        #expect(wizard.step == .review)
        wizard.restart()
        await wizard.measure()
        hidden.audioConnected = false
        f.devices = [paired, hidden]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .failed && f.radio.writes.isEmpty)
        f.devices = [paired]
        await app.rescan()
        wizard.restart()
        await wizard.measure()
        f.defaults.set([paired.id], forKey: "manualExclude")
        f.devices = [hidden]
        await app.rescan()
        wizard.connectionChanged()
        #expect(wizard.step == .failed)
    }
}
