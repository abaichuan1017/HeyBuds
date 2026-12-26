import Foundation
import HeyBudsProtocol

@MainActor final class Px8S2Session: AdditionalSession {
    private(set) var state = DeviceState()
    private(set) var model: DeviceModel?
    private(set) var ready = false
    var interactive = false
    var onChange: (() -> Void)?
    var onClose: ((String?) -> Void)?
    private let channel: ControlChannel<Px8S2Protocol.Reply>
    private let operations = RequestGate()
    private var active = false
    private var generation = UUID()
    private var poll: Task<Void,Never>?

    init(transport: EarbudTransport, name: String, catalog: ModelCatalog, timeout: Double = 3) {
        if Px8S2Protocol.matches(name) { model = catalog.model(id: Px8S2Protocol.modelID) }
        channel = ControlChannel(transport:transport, timeout:timeout,
                                 decode:{ Px8S2Protocol.reply($0).map { [$0] } ?? [] }, reset:{})
        channel.onClose = { [weak self] reason in self?.close(); self?.onClose?(reason) }
    }

    private func check(_ token: UUID) throws {
        try Task.checkCancellation()
        guard active, token == generation else { throw ProtocolError.disconnected }
    }

    private func rpc(_ key: Px8S2Protocol.Command, mode: NoiseMode? = nil) async throws -> Px8S2Protocol.Reply {
        let token = generation
        try check(token)
        let bytes = try mode.map(Px8S2Protocol.set) ?? Px8S2Protocol.get(key)
        let response = try await channel.request(bytes, matching:{ $0.command == key })
        try check(token)
        guard response.error == 0 else { throw ProtocolError.rejected(UInt8(clamping:response.error)) }
        return response
    }

    private func readNoise() async throws -> NoiseMode? {
        do {
            state.noise = try await rpc(.noise).mode
        } catch ProtocolError.rejected { state.noise = nil }
        if state.noise == nil { state.observedQueries.remove(Command.noise) }
        else { state.observedQueries.insert(Command.noise) }
        onChange?()
        return state.noise
    }

    private func readState() async throws {
        let percent = try await rpc(.battery).percent
        let charging = try await rpc(.charging).charging
        guard let percent, let charging else { throw ProtocolError.invalidPayload }
        state.batteries[.left] = BatteryReading(percent:percent, charging:charging)
        state.observedQueries.insert(Command.battery)
        _ = try await readNoise()
    }

    func open() async throws {
        guard !active, model != nil else { throw ProtocolError.unsupported }
        active = true
        let token = generation
        do {
            try await channel.open()
            try check(token)
            try await readState()
            try check(token)
            ready = true
            onChange?()
        } catch { if token == generation { close() }; throw error }
    }

    func initialize() async {
        guard ready else { return }
        poll?.cancel()
        let token = generation
        poll = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(self?.interactive == true ? 8 : 30)) } catch { return }
                guard let self, self.ready, self.generation == token else { return }
                await self.refresh()
            }
        }
    }

    func refresh() async {
        guard ready else { return }
        let token = generation
        do {
            try await operations.acquire(); defer { operations.release() }
            try check(token)
            try await readState()
        } catch {
            if token == generation { close(); onClose?(error.localizedDescription) }
        }
    }

    func canQuery(_ command: UInt16) -> Bool {
        model != nil && [Command.battery, Command.noise].contains(command)
    }

    func canWrite(_ command: UInt16, reading: UInt16? = nil) -> Bool {
        ready && state.noise != nil && command == Command.setNoise &&
        (reading == nil || reading == Command.noise) && state.observedQueries.contains(Command.noise)
    }

    func setNoise(_ mode: NoiseMode) async throws -> WriteOutcome {
        guard canWrite(Command.setNoise) else { throw ProtocolError.unsupported }
        let token = generation
        try await operations.acquire(); defer { operations.release() }
        try check(token)
        guard try await readNoise() != nil else { throw ProtocolError.unsupported }
        try check(token)
        _ = try await rpc(.setNoise, mode:mode)
        for attempt in 0..<4 {
            try check(token)
            if try await readNoise() == mode { return .confirmed }
            if attempt < 3 { try await Task.sleep(for:.milliseconds(180)) }
        }
        throw ProtocolError.readbackMismatch
    }

    func close() {
        ready = false; active = false; generation = UUID()
        poll?.cancel(); poll = nil; channel.close()
        state = DeviceState(); onChange?()
    }
}
