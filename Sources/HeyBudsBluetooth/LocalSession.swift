// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CryptoKit
import HeyBudsProtocol

/// For unlisted devices, learn values from this connection only. The persisted
/// profile describes approved choices, never packets or an unrestricted model.
@MainActor package final class LocalSession: AdditionalSession {
    package enum Trial: Equatable {
        case idle
        case first(LocalControl, LocalValue)
        case test(LocalControl, target: LocalValue, restore: LocalValue)
        case restore(LocalControl, target: LocalValue, original: LocalValue)
        case passed(LocalControl)
    }
    package let service: LocalService
    package private(set) var trial = Trial.idle
    package var awaitingRestore: Bool {
        if case .restore = trial { return true }
        return false
    }
    package private(set) var profile: LocalProfile
    private var applied: LocalProfile?
    package private(set) var needsReview = false
    package private(set) var available: Set<LocalControl> = []
    package private(set) var busy = false
    private var signature: String?
    private let link: any LocalLink
    private let supplemental: BLETransport?
    private var battery: BatteryReading?
    private let gate = RequestGate()
    private var poll: Task<Void, Never>?
    private var live = false
    private var lastRead = Date.distantPast
    private(set) var ready = false
    var interactive = false
    var onChange: (() -> Void)?
    var onClose: ((String?) -> Void)?

    init(transport: EarbudTransport, catalog: ModelCatalog, service: LocalService, saved: LocalProfile?,
         peer: String? = nil) throws {
        guard transport.serviceUUID == service.uuid,
              (service.isBLE ? peer.flatMap { Data(base64Encoded: $0) }?.count == 32 : peer == nil),
              saved.map({ $0.service == service && $0.peer == peer && $0.valid }) ?? true else {
            throw ProtocolError.unsupported
        }
        self.service = service
        supplemental = [.volume, .jbl].contains(service) ? transport as? BLETransport : nil
        profile = saved ?? LocalProfile(service: service, signature: "", peer: peer)
        applied = saved
        switch service {
        case .opo, .opoAlternate, .opoBLE: link = DeviceSession(transport: transport, name: "", catalog: catalog, family: .oppo)
        case .jbl: link = JBLSession(transport: transport, name: "", catalog: catalog, learning: true)
        case .volume, .battery:
            guard let reader = transport as? any StandardReader else { throw ProtocolError.unsupported }
            link = StandardLink(transport: reader)
        case .gaia, .edifier: link = try BrandSession(learning: service, transport: transport, catalog: catalog)
        case .maestro: link = GoogleSession(transport: transport, name: "", catalog: catalog, learning: true)
        case .fastPair: link = FastPairLink(transport: transport)
        }
        link.onChange = { [weak self] in
            guard let self, self.live else { return }
            if self.ready, self.signature != self.identity { self.invalidateProfile() }
            self.onChange?()
        }
        link.onClose = { [weak self] reason in
            guard let self, self.live else { return }
            self.close()
            self.onClose?(reason)
        }
    }

    private var identity: String {
        let parts = [service.rawValue, link.state.productID ?? "", link.state.firmware ?? ""]
        return Data(SHA256.hash(data: Data(parts.joined(separator: "\0").utf8))).base64EncodedString()
    }
    private func invalidateProfile() {
        signature = identity
        profile = LocalProfile(service: service, signature: identity, peer: profile.peer)
        applied = nil
        needsReview = true
        trial = .idle
        available = []
    }

    func open() async throws {
        guard !live else { throw ProtocolError.unsupported }
        live = true
        do {
            try await link.open()
            try await link.readStatus(initial: true)
            try Task.checkCancellation()
            guard live else { throw ProtocolError.disconnected }
            signature = identity
            if profile.signature.isEmpty { profile = .init(service: service, signature: identity, peer: profile.peer) }
            else if profile.signature != identity { invalidateProfile() }
            await scan(initial: true)
            try Task.checkCancellation()
            guard live, signature == identity, !available.isEmpty || !state.batteries.isEmpty || link.state.noise != nil ||
                    link.state.firmware != nil || !link.state.placement.isEmpty else { throw ProtocolError.unsupported }
            ready = true
            onChange?()
        } catch { close(); throw error }
    }

    func initialize() async {
        guard ready, poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(self?.interactive == true ? 8 : 45)) } catch { return }
                guard let self, self.ready else { return }
                await self.refresh(recheck: false)
            }
        }
    }
    func close() {
        guard live else { return }
        live = false; ready = false
        poll?.cancel(); poll = nil
        link.close()
        battery = nil
        trial = .idle
        available = []
        onChange?()
    }

    func refresh() async { await refresh(recheck: true) }
    private func refresh(recheck: Bool) async {
        guard ready, !busy else { return }
        do {
            try await gate.acquire(); defer { gate.release() }
            guard ready, !busy else { return }
            try await link.readStatus(initial: false)
            await scan(initial: recheck)
        } catch { if !Task.isCancelled { available = [] } }
        // A refresh can remove the control selected in Helper. Do not show
        // its test button for a different control, or drop a pending restore.
        switch trial {
        case .first(let key, _), .test(let key, _, _), .passed(let key):
            if !eligible(key) { trial = .idle }
        case .idle, .restore: break
        }
        onChange?()
    }

    private func scan(initial: Bool) async {
        var seen: Set<LocalControl> = []
        var readSwitches = false
        for key in service.controls {
            guard live, !Task.isCancelled else { return }
            if !initial && !available.contains(key) && profile.verified[key] == nil && key != .listening { continue }
            if service.family == .oppo {
                guard link.state.supportedCommands?.contains(key.query) == true else { continue }
                if key.feature != nil {
                    guard !readSwitches else { continue }
                    readSwitches = true
                    if let opo = link as? DeviceSession, let flags = try? await opo.localSwitches() {
                        for item in service.controls where item.feature.map({ flags[$0.switchID] != nil }) == true {
                            seen.insert(item)
                        }
                        if seen.contains(.game) { seen.remove(.gameHD) }
                    }
                    continue
                }
            }
            if let value = try? await link.sample(key),
               service.accepts(key, value) || (service == .jbl && key == .listening && value == .mode(.talkThru)) {
                // TalkThru is a readable state, never a learnable target.
                seen.insert(key)
            }
        }
        guard live, !Task.isCancelled else { return }
        let level = await supplemental?.additionalBattery()
        guard live, !Task.isCancelled else { return }
        battery = level
        available = seen
        lastRead = Date()
    }

    package var state: DeviceState {
        guard live else { return DeviceState() }
        var result = link.state
        if let battery, result.batteries.isEmpty {
            result.batteries[.left] = battery
            result.observedQueries.insert(Command.battery)
        }
        if service != .fastPair {
            if !available.contains(.listening) { result.noise = nil }
            if !available.contains(.equalizer) { result.eq = nil }
            if !available.contains(.spatial) { result.spatial = nil }
            result.switches = result.switches.filter { pair in available.contains { $0.feature?.switchID == pair.key } }
        }
        return result
    }

    package func eligible(_ key: LocalControl) -> Bool {
        guard ready, available.contains(key), signature == identity,
              let read = key.value(in: state), service.accepts(key, read) else { return false }
        if key == .listening && !link.reversibleListening { return false }
        if service.family == .oppo {
            return link.state.supportedCommands?.isSuperset(of: [key.query, key.write]) == true
        }
        return true
    }
    private var active: Set<LocalControl> {
        guard Date().timeIntervalSince(lastRead) < 120 else { return [] }
        guard let applied else { return [] }
        return Set(applied.verified.keys.filter(eligible))
    }
    package func isEnabled(_ key: LocalControl) -> Bool {
        Date().timeIntervalSince(lastRead) < 120 && applied?.verified[key] != nil && eligible(key)
    }
    var model: DeviceModel? { (applied ?? profile).model(active: active) }
    var availableFeatures: [FeatureDefinition] { service.controls.filter(isEnabled).compactMap(\.feature) }
    func canQuery(_ command: UInt16) -> Bool { ready && state.observedQueries.contains(command) }
    func canWrite(_ command: UInt16, reading: UInt16?) -> Bool {
        // Availability controls the view hierarchy. The app disables input
        // during an operation, and locked() rejects overlapping requests.
        ready && !awaitingRestore && active.contains { $0.write == command && (reading == nil || $0.query == reading) }
    }

    /// Hold the request gate across the complete before/write/after sequence.
    private func locked<T>(_ body: () async throws -> T) async throws -> T {
        guard ready, !busy else { throw ProtocolError.unsupported }
        busy = true; onChange?()
        defer { busy = false; onChange?() }
        try await gate.acquire(); defer { gate.release() }
        try Task.checkCancellation()
        guard ready, signature == identity else { throw ProtocolError.disconnected }
        return try await body()
    }

    package func resetTrial(manuallyRestored: Bool = false) {
        guard !busy, !awaitingRestore || manuallyRestored else { return }
        trial = .idle; onChange?()
    }
    package func capture(_ key: LocalControl, expectedMode: NoiseMode? = nil) async throws {
        try await locked {
            guard !awaitingRestore, eligible(key) else { throw ProtocolError.unsupported }
            let binding = identity
            let value = try await link.sample(key)
            try Task.checkCancellation()
            guard ready, identity == binding, eligible(key), service.accepts(key, value), key.value(in: state) == value else {
                throw ProtocolError.invalidPayload
            }
            if let expectedMode {
                guard key == .listening, case .mode(let mode) = value, mode.group == expectedMode.group else {
                    throw ProtocolError.readbackMismatch
                }
            }
            if case .first(let current, let first) = trial, current == key {
                guard value != first else { throw ProtocolError.readbackMismatch }
                if case .mode(let a) = first, case .mode(let b) = value, a.group == b.group {
                    throw ProtocolError.readbackMismatch
                }
                trial = .test(key, target: first, restore: value)
            } else if case .flag(let on) = value {
                // Boolean semantics are defined by the service. Let the user
                // try the opposite setting, then explicitly restore this one.
                trial = .test(key, target: .flag(!on), restore: value)
            } else {
                trial = .first(key, value)
            }
        }
    }

    package func testNext(beforeFirstWrite: (LocalControl) throws -> Void = { _ in }) async throws {
        try await locked {
            switch trial {
            case .test(let key, let target, let restore):
                try await switchTo(key, target, from: restore, beforeWrite: beforeFirstWrite)
                trial = .restore(key, target: restore, original: target)
            case .restore(let key, let target, let original):
                try await switchTo(key, target, from: original)
                profile.verified[key, default: []].formUnion([target, original])
                trial = .passed(key)
            default: throw ProtocolError.unsupported
            }
        }
    }

    private func switchTo(_ key: LocalControl, _ target: LocalValue, from expected: LocalValue?, beforeWrite: (LocalControl) throws -> Void = { _ in }) async throws {
        let binding = identity
        guard eligible(key), service.accepts(key, target) else { throw ProtocolError.unsupported }
        let before = try await link.sample(key)
        try Task.checkCancellation()
        guard ready, identity == binding, eligible(key), before == key.value(in: state),
              expected == nil || expected == before, target != before else { throw ProtocolError.readbackMismatch }
        try beforeWrite(key)
        let result = try await link.apply(key, target)
        try Task.checkCancellation()
        guard result == .confirmed, ready, identity == binding, eligible(key),
              key.value(in: state) == target else { throw ProtocolError.readbackMismatch }
    }

    private func use(_ key: LocalControl, _ target: LocalValue) async throws -> WriteOutcome {
        try await locked {
            guard !awaitingRestore, active.contains(key), applied?.verified[key]?.contains(target) == true else {
                throw ProtocolError.unsupported
            }
            try await switchTo(key, target, from: nil)
            return .confirmed
        }
    }
    func setNoise(_ mode: NoiseMode) async throws -> WriteOutcome { try await use(.listening, .mode(mode)) }
    func setEQ(_ id: UInt8) async throws -> WriteOutcome { try await use(.equalizer, .preset(id)) }
    func setSpatial(_ id: UInt8) async throws -> WriteOutcome { try await use(.spatial, .scene(id)) }
    func setFeature(_ feature: FeatureDefinition, enabled: Bool) async throws -> WriteOutcome {
        guard let key = active.first(where: { $0.feature == feature }) else { throw ProtocolError.unsupported }
        return try await use(key, .flag(enabled))
    }
}
