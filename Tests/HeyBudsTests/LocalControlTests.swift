// SPDX-License-Identifier: GPL-3.0-or-later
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
    var preset: UInt8 = 1
    var scene: UInt8 = 0
    var product: [UInt8] = [1, 2, 3]
    var caps: [UInt8] = [0x91, 5, 2, 0, 0, 0x80]
    var packets: [OPOFrame] = []
    var onWrite: (() -> Void)?
    var ignore = false
    var malformed = false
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
        case Command.noise: if !malformed { payload += [1, 1, UInt8(truncatingIfNeeded: mode), UInt8(mode >> 8)] }
        case Command.switches: payload += [2, 4, wear, 6, game]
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
                mode = entry.report
            }
        case Command.setSwitch:
            if !ignore {
                if frame.payload[0] == 4 { wear = frame.payload[1] }
                else if frame.payload[0] == 6 { game = frame.payload[1] }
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
        var services = AppServices()
        services.monitor = nil
        services.observeOutputs = nil
        services.hasCompetitor = { false }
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
        app = AppModel(catalog: try ModelCatalog(), defaults: defaults, services: services)
        app.candidates = devices
        app.selectedID = device.id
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
    f.app.saveLocal(f.device)
    #expect(f.app.localProfiles.saved(for: f.device) == link.profile)
    #expect(f.app.features.contains(FeatureDefinition("wear",4)))
    #expect(f.app.model?.noiseOptions.map(\.mode) == [.off, .deep])
    #expect(f.app.presets.map(\.id) == [1,2] && f.app.model?.spatialModes == [0,1])
    #expect(f.app.session?.canSetFeature(FeatureDefinition("game",6)) == true)
    #expect(f.app.canWrite(Command.setNoise, reading: Command.noise))
    let report = LocalReport(device: f.device, session: link, scanned: true)
    let feedback = try #require(DeviceFeedback(model: "New Buds 2026", outcome: .controls(report)))
    #expect(!feedback.text.contains(f.device.name) && !feedback.text.contains(f.device.classicAddress!))
    #expect(!feedback.text.contains("030201") && !feedback.text.contains(link.profile.signature))
    #expect(!feedback.text.contains("51%") && feedback.title == "[Controls] New Buds 2026")
    let saved = try #require((f.defaults.dictionary(forKey: "localControls.v1") as? [String: Data])?.values.first)
    let raw = String(decoding: saved, as: UTF8.self)
    #expect(!raw.contains(f.device.name) && !raw.contains(f.device.classicAddress!) && !raw.contains("030201"))
    let total = f.radio.writes.count
    try f.recreate()
    await f.app.panelOpened()
    try await waitForLocal { f.app.ready }
    #expect(f.radio.openCount == 2 && f.radio.writes.count == total)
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
    f.app.finishLearning(f.device)
    #expect(!f.radio.active && f.app.localProfiles.saved(for: f.device) == nil)
}

@MainActor @Test func localProfilesRecheckIdentityCapabilityAndStopOnChangedService() async throws {
    let f = try LocalFixture()
    defer { f.clean() }
    let original = try await f.start()
    try await original.capture(.game)
    try await original.testNext()
    try await original.testNext()
    f.app.saveLocal(f.device)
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
    f.app.saveLocal(device)
    #expect(f.app.localProfiles.saved(for: device) == nil)
    await #expect(throws: ProtocolError.unsupported) { try await link.capture(.game) }
    try await link.testNext()
    f.app.saveLocal(device)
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
