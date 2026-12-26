// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

/// Common lifetime and eligibility for model-bound accessories. Each subclass
/// owns its wire protocol, including how a *fresh* response confirms a write.
@MainActor class AccessorySession<Reply>: AdditionalSession {
    enum Change {
        case noise(NoiseMode), preset(UInt8), toggle(FeatureDefinition, Bool), prompt(UInt8)
    }
    let channel: ControlChannel<Reply>
    private let catalogModel: DeviceModel?
    private let operations = RequestGate()
    private var inUse = false
    private var ended = false
    private var refreshTask: Task<Void, Never>?
    private var lastRead = ContinuousClock.now
    private(set) var ready = false
    var state = DeviceState()
    var onChange: (() -> Void)?
    var onClose: ((String?) -> Void)?
    var interactive = false {
        didSet {
            guard oldValue != interactive, ready else { return }
            scheduleRefresh(immediate: interactive && lastRead.duration(to: .now) >= .seconds(3))
        }
    }

    init(channel: ControlChannel<Reply>, name: String, catalog: ModelCatalog, family: EarbudFamily) {
        self.channel = channel
        catalogModel = catalog.model(productID: nil, name: name, matching: family)
        channel.onClose = { [weak self] reason in
            guard let self, !self.ended else { return }
            self.close()
            self.onClose?(reason)
        }
    }

    var allowedModes: Set<NoiseMode>? { nil }
    var preferredMode: NoiseMode? { nil }
    var model: DeviceModel? {
        guard let catalogModel, ready else { return nil }
        return catalogModel.observed(noise: state.noise != nil, levels: allowedModes, preferred: preferredMode, equalizer: state.eq != nil)
    }
    var availableFeatures: [FeatureDefinition] {
        guard ready, let model else { return [] }
        var features = model.features
        if model.supportsGame { features.append(FeatureDefinition("game", 6)) }
        return features.filter { state.switches[$0.switchID] != nil }
    }
    func canQuery(_ command: UInt16) -> Bool { ready && state.observedQueries.contains(command) }
    func canWrite(_ command: UInt16, reading: UInt16? = nil) -> Bool {
        guard ready, let model else { return false }
        let query: UInt16
        switch command {
        case Command.setNoise where !model.noiseOptions.isEmpty: query = Command.noise
        case Command.setEQ where !model.presets.isEmpty: query = Command.equalizer
        case Command.setSwitch where !availableFeatures.isEmpty: query = Command.switches
        default: return false
        }
        return (reading == nil || reading == query) && canQuery(query)
    }

    func readStatus(opening: Bool) async throws { throw ProtocolError.unsupported }
    func apply(_ change: Change) async throws { throw ProtocolError.unsupported }

    final func check() throws {
        try Task.checkCancellation()
        guard inUse, !ended else { throw ProtocolError.disconnected }
    }

    final func open() async throws {
        guard catalogModel != nil, !inUse, !ended else { throw ProtocolError.unsupported }
        inUse = true
        do {
            try await channel.open()
            try check()
            try await readStatus(opening: true)
            try check()
            guard !state.observedQueries.isEmpty else { throw ProtocolError.invalidPayload }
            lastRead = .now
            ready = true
            onChange?()
        } catch { close(); throw error }
    }
    final func initialize() async { scheduleRefresh() }
    private func scheduleRefresh(immediate: Bool = false) {
        guard ready else { return }
        // Cancel only a sleeping timer. Cancelling an in-flight radio read
        // can invalidate the current channel on protocols without request IDs.
        refreshTask?.cancel()
        let delay: Duration = immediate ? .zero : .seconds(interactive ? 15 : 90)
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.ready, !Task.isCancelled else { return }
            self.refreshTask = nil
            await self.refresh()
        }
    }
    final func refresh() async {
        guard ready else { return }
        do {
            try await operations.acquire()
            defer { operations.release() }
            try check()
            try await readStatus(opening: false)
            try check()
            lastRead = .now
            scheduleRefresh()
            onChange?()
        } catch {
            guard !ended, !Task.isCancelled else { return }
            close()
            onClose?(error.localizedDescription)
        }
    }
    final func close() {
        guard !ended else { return }
        ended = true
        ready = false
        refreshTask?.cancel()
        refreshTask = nil
        channel.close()
        state = DeviceState()
    }

    private func write(_ change: Change) async throws -> WriteOutcome {
        try await operations.acquire()
        defer { operations.release() }
        try check()
        guard let model else { throw ProtocolError.unsupported }
        switch change {
        case .noise(let mode):
            guard canWrite(Command.setNoise), model.noiseOptions.contains(where: { $0.mode == mode }) else { throw ProtocolError.unsupported }
        case .preset(let id):
            guard canWrite(Command.setEQ), model.presets.contains(where: { $0.id == id }) else { throw ProtocolError.unsupported }
        case .toggle(let feature, _):
            guard canWrite(Command.setSwitch), availableFeatures.contains(feature) else { throw ProtocolError.unsupported }
        case .prompt: break
        }
        try await apply(change)
        try check()
        onChange?()
        return .confirmed
    }

    final func setNoise(_ mode: NoiseMode) async throws -> WriteOutcome { try await write(.noise(mode)) }
    final func setEQ(_ id: UInt8) async throws -> WriteOutcome { try await write(.preset(id)) }
    final func setFeature(_ feature: FeatureDefinition, enabled: Bool) async throws -> WriteOutcome {
        try await write(.toggle(feature, enabled))
    }
    final func setPrompt(_ value: UInt8) async throws -> WriteOutcome { try await write(.prompt(value)) }
}
