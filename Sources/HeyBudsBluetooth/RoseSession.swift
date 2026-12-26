// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class RoseSession: AccessorySession<RoseReport> {
    private var encoder = RoseCodec()
    private var level: NoiseMode?
    private let endpointOK: Bool
    private var latest: [RoseReport.Field: [UInt8]] = [:]

    init(transport: EarbudTransport, name: String, catalog: ModelCatalog, timeout: Double = 3) {
        endpointOK = transport.serviceUUID?.uppercased() == EarbudFamily.rose.serviceUUID
        var decoder = RoseCodec()
        var newest: UInt8?
        let link = ControlChannel<RoseReport>(transport: transport, timeout: timeout, decode: { data in
            // Filter before dispatch. Only a forward RX sequence (including
            // wraparound) can both change visible state and satisfy a read.
            decoder.feed(data).filter { report in
                guard !report.acknowledgement, !report.values.isEmpty else { return false }
                if let previous = newest, !(1...127).contains(report.sequence &- previous) { return false }
                newest = report.sequence
                return true
            }
        }, reset: { decoder = RoseCodec(); newest = nil })
        super.init(channel: link, name: name, catalog: catalog, family: .rose)
        link.onMessage = { [weak self] report in
            guard let self else { return }
            self.latest.merge(report.values) { _, new in new }
            report.merge(into: &self.state, level: &self.level)
            if self.ready { self.onChange?() }
        }
    }
    override var preferredMode: NoiseMode? { level }
    override var allowedModes: Set<NoiseMode>? {
        level == nil ? [.off, .anc, .transparency, .wind] : [.off, .deep, .medium, .light, .transparency, .wind]
    }
    override func readStatus(opening: Bool) async throws {
        guard endpointOK else { throw ProtocolError.unsupported }
        _ = try await channel.request(encoder.query()) { $0.hasIdentityReading }
    }

    override func apply(_ change: Change) async throws {
        switch change {
        case .noise(let mode):
            if let wire = RoseReport.modes.first(where: { $0.value == mode })?.key {
                try await set(.noise, wire)
            } else if let wire = RoseReport.strengths.first(where: { $0.value == mode })?.key, level != nil {
                if state.noise?.group != .anc || state.noise == .wind { try await set(.noise, 1) }
                try check()
                if level != mode { try await set(.level, wire) }
            } else { throw ProtocolError.unsupported }
        case .preset(let id): try await set(.preset, id)
        case .toggle(let feature, let enabled) where feature == FeatureDefinition("game", 6):
            try await set(.game, enabled ? 1 : 0)
        default: throw ProtocolError.unsupported
        }
    }

    private func set(_ field: RoseReport.Field, _ wire: UInt8) async throws {
        // Never use the FE acknowledgement as a state sample. A delayed
        // transition may require a second read, but never a duplicate write.
        try await channel.send(encoder.set(field, to: wire))
        let read: [RoseReport.Field] = field == .level || (field == .noise && wire == 1 && level != nil) ? [.noise, .level] : [field]
        let started = ContinuousClock.now
        for delay in [100, 450, 950, 1600, 2400, 3300, 4200, 5000] {
            if started.duration(to: .now) > .seconds(5) { break }
            try await Task.sleep(until: started.advanced(by: .milliseconds(delay)), clock: .continuous)
            try check()
            let sample = try await channel.request(encoder.query(read)) { result in
                read.allSatisfy { result.values[$0] != nil }
            }
            try check()
            guard read.allSatisfy({ sample.values[$0] == latest[$0] }) else { continue }
            if sample.values[field] == [wire], field != .level || sample.values[.noise] == [1] { return }
        }
        throw ProtocolError.readbackMismatch
    }
}
