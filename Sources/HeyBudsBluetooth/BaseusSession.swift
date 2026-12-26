// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class BaseusSession: AccessorySession<BaseusReport> {
    private let profile: BaseusProfile?
    private var rejection: UInt8?
    private var pendingWrite: UInt8?

    init(transport: EarbudTransport, name: String, catalog: ModelCatalog, timeout: Double = 3) {
        let selected = BaseusProfile.named(name)
        let valid = selected != nil && transport.serviceUUID?.uppercased() == BaseusProfile.service &&
            catalog.model(productID: nil, name: name, matching: .baseus)?.id == selected?.modelID
        profile = valid ? selected : nil
        let link = ControlChannel<BaseusReport>(transport: transport, timeout: timeout,
            decode: { data in selected?.decode(data).map { [$0] } ?? [] }, reset: {})
        super.init(channel: link, name: valid ? name : "", catalog: catalog, family: .baseus)
        // The first notification may precede CoreBluetooth's subscription completion.
        link.onMessage = { [weak self] report in self?.receive(report) }
    }

    private func receive(_ report: BaseusReport) {
        guard let profile else { return }
        switch report {
        case .buds(let left, let right):
            // On the plain devices zero can mean a passive, seated bud.
            for (slot, value) in [(BatterySlot.left, left), (.right, right)] {
                state.batteries[slot] = value == 0 && profile != .ultra ? nil : BatteryReading(percent: Int(value))
            }
            state.observedQueries.insert(Command.battery)
        case .enclosure(let level, let charging):
            state.batteries[.enclosure] = BatteryReading(percent: Int(level), charging: charging)
        case .firmware(let value):
            state.firmware = value
            state.observedQueries.insert(Command.firmware)
        case .rejected(let code):
            if code == pendingWrite { rejection = code }
            return
        case .noise, .game:
            // Unsolicited pushes and flat ACKs never complete a control write.
            return
        }
        if ready { onChange?() }
    }

    private func readNoise(optional: Bool = false) async throws -> BaseusReport {
        let report = try await channel.request(BaseusProfile.ultraPacket(0x33), retireOnTimeout: !optional) {
            if case .noise = $0 { return true }
            return false
        }
        try check()
        guard case .noise(let mode, _, _) = report else { throw ProtocolError.invalidPayload }
        state.noise = mode
        state.observedQueries.insert(Command.noise)
        return report
    }

    private func readGame(optional: Bool = false) async throws -> Bool {
        let request = profile == .ultra ? BaseusProfile.ultraPacket(0x23) : Data([0xBA, 1])
        let reply = try await channel.request(request, retireOnTimeout: !optional) {
            if case .game = $0 { return true }
            return false
        }
        try check()
        guard case .game(let enabled) = reply else { throw ProtocolError.invalidPayload }
        state.switches[6] = enabled
        state.observedQueries.insert(Command.switches)
        return enabled
    }

    override func readStatus(opening: Bool) async throws {
        guard let profile else { throw ProtocolError.unsupported }
        if !opening {
            state.batteries = state.batteries.filter { Date().timeIntervalSince($0.value.updatedAt) < 120 }
        }
        guard let request = profile.batteryRequest else {
            // A single Pro push can arrive between open and installing a
            // request matcher. Check the recorded report across that gap.
            let deadline = ContinuousClock.now.advanced(by: .seconds(channel.timeout))
            while opening && !state.observedQueries.contains(Command.battery) {
                guard ContinuousClock.now < deadline else { throw ProtocolError.timeout(Command.battery) }
                try await Task.sleep(for: .milliseconds(20))
                try check()
            }
            return
        }
        if !opening || !state.observedQueries.contains(Command.battery) {
            _ = try await channel.request(request) {
                if case .buds = $0 { return true }
                return false
            }
            try check()
        }
        // An optional probe that times out is not reused on this connection.
        if profile == .ultra && (opening || canQuery(Command.noise)) {
            do { _ = try await readNoise(optional: opening) }
            catch ProtocolError.timeout(0) where opening { try check() }
        }
        if opening || canQuery(Command.switches) {
            do { _ = try await readGame(optional: opening) }
            catch ProtocolError.timeout(0) where opening { try check() }
        }
    }

    override func apply(_ change: Change) async throws {
        guard let profile, profile != .pro else { throw ProtocolError.unsupported }
        let bytes: Data
        let expected: BaseusReport
        let opcode: UInt8
        switch change {
        case .noise(let mode) where profile == .ultra:
            // Keep the user's remembered ANC scene / transparency selection.
            guard case .noise(_, let anc, let transparency) = try await readNoise() else { throw ProtocolError.invalidPayload }
            let value: [UInt8]
            switch mode {
            case .off: value = [0, 255]
            case .anc: value = [1, anc]
            case .transparency: value = [2, transparency]
            default: throw ProtocolError.unsupported
            }
            opcode = 0x34
            bytes = BaseusProfile.ultraPacket(opcode, write: value)
            expected = .noise(mode, anc: anc, transparency: transparency)
        case .toggle(FeatureDefinition("game", 6), let enabled):
            let value: UInt8 = enabled ? 1 : 0
            opcode = 0x24
            bytes = profile == .ultra ? BaseusProfile.ultraPacket(opcode, write: [value]) : Data([0xBA, opcode, value])
            expected = .game(enabled)
        default: throw ProtocolError.unsupported
        }
        rejection = nil
        pendingWrite = opcode
        defer { pendingWrite = nil }
        try await channel.send(bytes)
        for delay in [150, 450, 900] {
            try await Task.sleep(for: .milliseconds(delay))
            try check()
            let actual: BaseusReport
            if opcode == 0x34 { actual = try await readNoise() }
            else { actual = .game(try await readGame()) }
            onChange?()
            if rejection == opcode { throw ProtocolError.rejected(0x0B) }
            if actual == expected { return }
        }
        throw ProtocolError.readbackMismatch
    }
}
