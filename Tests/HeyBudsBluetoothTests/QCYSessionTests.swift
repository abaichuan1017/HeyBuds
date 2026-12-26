// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsBluetooth
@testable import HeyBudsProtocol

@MainActor private final class CompanionRadio: QCYReader, BLESubmitting {
    let label = "Simulated GATT"
    var serviceUUID: String? = "A001"
    let qcyProfile: QCYProfile?
    init(_ profile: QCYProfile) { qcyProfile = profile }
    var onEvent: ((TransportEvent) -> Void)?
    var reads: [QCYRead] = []
    var sent: [Data] = []
    var firmware = Data([2, 3, 4, 2, 3, 4])
    var battery = Data([90, 80, 0])
    var status = Data([255, 10, 9, 1, 2, 0x2D, 1, 0, 0x1D, 2, 10, 16])
    var active = false
    var staleReads = 0
    var apply = true
    var mode: [UInt8] = [1, 3, 1]
    func open() async throws { active = true }
    func close() { active = false }
    func readQCY(_ key: QCYRead) async throws -> Data {
        guard active else { throw ProtocolError.disconnected }
        reads.append(key)
        switch key {
        case .firmware: return firmware
        case .battery: return battery
        case .status:
            if staleReads > 0 { staleReads -= 1; return status }
            if let last = sent.last, apply { return last }
            return status
        }
    }
    var blockedGameRead = false
    let capacity = BLEWriteCapacity()
    var waiting = false
    func submit(_ bytes: Data, willWrite: () throws -> Void) async throws {
        if blockedGameRead, bytes == QCYReport.Field.game.query {
            try await capacity.send(canSend: { waiting = true; return !blockedGameRead }) { try willWrite() }
        } else { try willWrite() }
        try await send(bytes) // response precedes write completion
    }
    func send(_ bytes: Data) async throws {
        guard active else { throw ProtocolError.disconnected }
        sent.append(bytes)
        if qcyProfile == .crossky {
            // The device can echo every write even if it did not take effect.
            onEvent?(.data(bytes))
        } else if bytes == QCYReport.Field.noise.query {
            onEvent?(.data(try QCYReport.encode(.noise, mode, profile: .melo)))
        } else if bytes == QCYReport.Field.game.query {
            onEvent?(.data(Data([0xFF, 3, 9, 1, 2])))
        } else if let report = QCYReport(bytes, profile: .melo), let value = report.fields[.noise] {
            if apply { mode = value }
            onEvent?(.data(bytes))
        }
    }
}

@Test func qcyCompanionRequiresModelEvidenceAndUniqueIdentifier() {
    var crossky = BLECandidates(name: "QCY Crossky C50S", profile: .qcy)
    let a = UUID(), b = UUID()
    #expect(crossky.include(a, name: "QCY Crossky C50S-APP", services: ["FE2C"]) == false)
    #expect(crossky.include(a, name: "QCY Crossky C50", services: ["FEE8"]) == false)
    #expect(crossky.include(a, name: "QCY Crossky C50S-APP", services: ["FEE8"]) == true)
    #expect(crossky.include(a, name: "QCY Crossky C50S", services: ["A001"]) == true)
    #expect(crossky.unique == a)
    #expect(crossky.include(b, name: "QCY Crossky C50S-APP", services: ["FEE8"]) == true)
    #expect(crossky.ambiguous && crossky.unique == nil)
    crossky.reset()
    #expect(crossky.unique == nil && !crossky.ambiguous)
    let manufacturer = Data([0x1C, 0x52, 0x4D, 0x4A] + Array(repeating: 0, count: 6))
    #expect(crossky.include(b, name: "QCY Crossky C50S", services: ["A001"], manufacturer: manufacturer) == false)
    for unverifiedFirst in [true, false] {
        var scan = BLECandidates(name: "QCY Crossky C50S", profile: .qcy)
        let expected = unverifiedFirst ? [b, a] : [a, b]
        for id in expected {
            scan.include(id, name: "QCY Crossky C50S-APP", services: id == a ? ["FEE8"] : [])
        }
        #expect(scan.ambiguous && scan.unique == nil)
    }
    for connectedFirst in [true, false] {
        var cached = BLECandidates(name: "QCY Crossky C50S", profile: .qcy)
        for cachedName in [connectedFirst, !connectedFirst] {
            cached.include(a, name: "QCY Crossky C50S", services: ["A001"], manufacturer: cachedName ? nil : manufacturer)
        }
        #expect(cached.unique == nil)
    }
    var melo = BLECandidates(name: "QCY MeloBuds Pro", profile: .qcy)
    #expect(melo.include(a, name: "QCY MeloBuds Pro", services: ["A001"]) == false)
    #expect(melo.unique == nil)
    #expect(melo.include(a, name: "QCY MeloBuds Pro", services: [], manufacturer: Data(manufacturer.prefix(4))) == false)
    #expect(melo.include(a, name: "QCY Crossky C50S-APP", services: [], manufacturer: manufacturer) == false)
    #expect(melo.include(a, name: nil, services: [], manufacturer: manufacturer) == true)
    #expect(melo.unique == a)
    #expect(melo.include(b, name: "QCY MeloBuds Pro", services: ["A001"]) == false)
    #expect(melo.ambiguous)
}

@Test func bleAliasesAndServiceCollisionsNeverSelectTheFirstDevice() {
    let a = UUID(), b = UUID()
    var baseus = BLECandidates(name: "Baseus Bass BP1 Ultra", profile: .baseus)
    #expect(baseus.include(a, name: "BP1 Ultra", services: ["FE2C"]) == false)
    #expect(baseus.include(a, name: "Bass BC1", services: [BaseusProfile.service]) == false)
    #expect(baseus.include(a, name: "BP1 Ultra", services: [BaseusProfile.service]) == true)
    #expect(baseus.unique == a)
    var opo = BLECandidates(name: "My buds", profile: .oppo)
    #expect(opo.include(a, name: "MY BUDS", services: [BLEControlProfile.oppo.service]) == true)
    #expect(opo.include(b, name: "my buds", services: [BLEControlProfile.oppo.service]) == true)
    #expect(opo.unique == nil && opo.ambiguous)
}

@Test func qcyStrictLengthsAndControlSeparation() throws {
    let catalog = try ModelCatalog()
    #expect(EarbudFamily.qcy.classicServiceUUIDs.isEmpty)
    #expect(catalog.models.filter { $0.family == .qcy }.count == 2)
    #expect(catalog.routingFamily(name: "QCY Crossky C50S", services: [.qcy, .oppo]) == nil)
    #expect(QCYProfile.named("QCY Crossky C50") == nil)
    #expect(QCYProfile.named("MeloBuds Pro") == nil)
    for data: [UInt8] in [[], [0xFF, 1, 9], [0xFF, 2, 9, 1], [0xFF, 1, 9, 1, 1],
                            [0xFF, 6, 9, 1, 1, 9, 1, 2], [0xFF, 3, 9, 200, 1]] {
        #expect(QCYReport(Data(data), profile: .crossky) == nil)
    }
    #expect(throws: ProtocolError.invalidPayload) { try QCYProfile.crossky.battery(Data([5, 6, 128])) }
    #expect(throws: ProtocolError.invalidPayload) { try QCYProfile.melo.battery(Data([5, 6])) }
    let battery = try QCYProfile.melo.battery(Data([0x80 | 75, 28, 0]))
    #expect(battery[.left]?.charging == true && battery[.left]?.percent == 75 && battery[.enclosure] == nil)
    #expect(throws: ProtocolError.unsupported) { try QCYReport.encode(.noise, [1, 1, 2], profile: .crossky) }
    #expect(throws: ProtocolError.unsupported) { try QCYReport.encode(.noise, [1, 4, 1], profile: .melo) }
    #expect(throws: ProtocolError.unsupported) { try QCYReport.encode(.prompt, [6, 16], profile: .melo) }
    #expect(throws: ProtocolError.unsupported) { try QCYReport.encode(.prompt, [8, 16], profile: .crossky) }
}

@Test @MainActor func qcyC50OnlyFreshExplicitReadCanConfirmAndMissingFieldsAreRetired() async throws {
    let radio = CompanionRadio(.crossky)
    let session = QCYSession(transport: radio, name: "QCY Crossky C50S", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.state.firmware == "2.3.4" && session.state.batteries[.enclosure] == nil)
    #expect(session.state.promptVolume == 10 && session.state.noise == nil)
    #expect(session.model?.noiseOptions.isEmpty == true && !session.canWrite(Command.setNoise))
    #expect(Set(session.availableFeatures.map(\.switchID)) == [6, 0x1B])
    #expect(radio.reads == [.firmware, .battery, .status] && radio.sent.isEmpty)
    radio.staleReads = 2
    #expect(try await session.setPrompt(12) == .confirmed)
    #expect(radio.sent == [Data([0xFF, 4, 0x1D, 2, 12, 16])])
    #expect(radio.reads.filter { $0 == .status }.count == 4)
    #expect(session.state.promptVolume == 12 && session.availableFeatures.isEmpty)
}

@Test @MainActor func qcyC50EchoAndStaleSnapshotCannotConfirmPrompt() async throws {
    let radio = CompanionRadio(.crossky)
    radio.apply = false
    let session = QCYSession(transport: radio, name: "QCY Crossky C50S", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    do { _ = try await session.setPrompt(6); Issue.record("Echo accepted as a state read") }
    catch { #expect(error as? ProtocolError == .readbackMismatch) }
    #expect(session.state.promptVolume == 10 && radio.sent.count == 1)
    #expect(radio.reads.filter { $0 == .status }.count == 5)
}

@Test @MainActor func qcyMeloReadsBackTheModeAndPreservesTheLastScene() async throws {
    let radio = CompanionRadio(.melo)
    let session = QCYSession(transport: radio, name: "QCY MeloBuds Pro", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.state.noise == .anc && session.state.promptVolume == nil)
    #expect(session.availableFeatures.map(\.switchID) == [6])
    #expect(try await session.setNoise(.off) == .confirmed)
    #expect(try await session.setNoise(.anc) == .confirmed)
    #expect(radio.mode == [1, 3, 1])
    #expect(radio.reads == [.battery])
    #expect(radio.sent.filter { $0 == QCYReport.Field.noise.query }.count == 3)
    #expect(radio.sent.filter { $0.count > 5 }.count == 2)
}

@Test @MainActor func qcyMismatchNeverQueriesAnotherProfile() async throws {
    let radio = CompanionRadio(.melo)
    let session = QCYSession(transport: radio, name: "QCY Crossky C50S", catalog: try ModelCatalog())
    do { try await session.open(); Issue.record("Wrong companion accepted") }
    catch { #expect(error as? ProtocolError == .unsupported) }
    #expect(!radio.active && radio.sent.isEmpty && radio.reads.isEmpty)
}

@Test @MainActor func qcyMissingFirmwareDoesNotHideValidControlsOrInventBattery() async throws {
    let radio = CompanionRadio(.crossky)
    radio.battery = Data([0,0,0])
    radio.firmware = Data([1,2,3])
    let session = QCYSession(transport: radio, name: "QCY Crossky C50S", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    #expect(session.state.firmware == nil && !session.canQuery(Command.battery))
    #expect(session.state.promptVolume == 10)
    radio.firmware = Data([2,3,4,2,3,4])
    await session.refresh()
    #expect(session.state.firmware == "2.3.4")
    radio.firmware = Data()
    radio.status = Data([255,0])
    let empty = QCYSession(transport: radio, name: "QCY Crossky C50S", catalog: try ModelCatalog())
    session.close()
    await #expect(throws: ProtocolError.invalidPayload) { try await empty.open() }
}

@Test func qcyMeloDoesNotPublishAnUnrequestedFeature() throws {
    let report = try #require(QCYReport(Data([255, 8, 0x17, 3, 2, 0, 0, 9, 1, 1]), profile: .melo))
    var state = DeviceState()
    report.update(&state, only: .noise)
    #expect(state.noise == .off && state.switches.isEmpty)
}

@Test func classicCompanionRequiresStableMatchingAudioAndModel() {
    func device(_ name: String = "QCY MeloBuds Pro") -> DeviceCandidate {
        DeviceCandidate(id: "fixture", name: name, audioConnected: true, classicAddress: "test", family: .qcy)
    }
    let original = device()
    #expect(original.stillMatchesCompanion(original))
    #expect(!device("QCY Crossky C50S").stillMatchesCompanion(original))
    var changed = original
    changed.audioConnected = false
    #expect(!changed.stillMatchesCompanion(original))
    changed = original
    changed.permitsVendorBLE = false
    #expect(!changed.stillMatchesCompanion(original))
    changed = original
    changed.advertisedControlFamilies = [.xiaomi]
    #expect(!changed.stillMatchesCompanion(original))
}

@Test @MainActor func qcyMeloRejectsDelayedEchoWhileReadIsBlocked() async throws {
    let radio = CompanionRadio(.melo)
    let session = QCYSession(transport: radio, name: "QCY MeloBuds Pro", catalog: try ModelCatalog())
    defer { session.close() }
    try await session.open()
    let game = try #require(session.availableFeatures.first)
    radio.blockedGameRead = true
    let task = Task { try await session.setFeature(game, enabled: true) }
    let deadline = ContinuousClock.now + .seconds(1)
    while !radio.waiting && ContinuousClock.now < deadline { await Task.yield() }
    try #require(radio.waiting)
    radio.onEvent?(.data(Data([255,3,9,1,1])))
    radio.blockedGameRead = false
    radio.capacity.signal()
    await #expect(throws: ProtocolError.readbackMismatch) { try await task.value }
    #expect(session.state.switches[6] == false)
    #expect(radio.sent.filter { $0 == Data([255,3,9,1,1]) }.count == 1)
}

@Test func baseusFullConnectedAliasesDenyConflictingShortAdvertisements() {
    for model in [BaseusProfile.ultra, .bc1, .mc1] {
        for alias in [model.name] + (model == .ultra ? ["Bass BP1 Ultra"] : []) {
            var scan = BLECandidates(name: model.name, profile: .baseus)
            let a = UUID(), b = UUID()
            #expect(scan.conflicts(with: alias))
            #expect(scan.include(a, name: alias, services: [BaseusProfile.service]) == false)
            #expect(scan.unique == nil)
            #expect(scan.include(b, name: model.advertisingNames[0], services: [BaseusProfile.service]) == true)
            #expect(scan.ambiguous && scan.unique == nil)
            scan.reset()
            scan.include(a, name: alias, services: [BaseusProfile.service])
            scan.include(a, name: model.advertisingNames[0], services: [BaseusProfile.service])
            #expect(scan.unique == a)
        }
    }
}
