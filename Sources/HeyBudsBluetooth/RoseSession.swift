// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class RoseSession: AccessorySession<RoseReport> {
    private var encoder = RoseCodec()
    private var level: NoiseMode?
    private let endpointOK: Bool
    private var latest: UInt8?

    init(transport: EarbudTransport, name: String, catalog: ModelCatalog, timeout: Double = 3) {
        endpointOK = transport.serviceUUID?.uppercased() == EarbudFamily.rose.serviceUUID
        var decoder = RoseCodec()
        let link = ControlChannel<RoseReport>(transport: transport, timeout: timeout,
            decode: { decoder.feed($0) }, reset: { decoder = RoseCodec() })
        super.init(channel: link, name: name, catalog: catalog, family: .rose)
        link.onMessage = { [weak self] report in
            guard let self, !report.acknowledgement, !report.values.isEmpty, self.latest != report.sequence else { return }
            self.latest = report.sequence
            report.merge(into: &self.state, level: &self.level)
            if self.ready { self.onChange?() }
        }
    }
    override var allowedModes: Set<NoiseMode>? {
        level == nil ? [.off, .anc, .transparency, .wind] : [.off, .deep, .medium, .light, .transparency, .wind]
    }
    override func readStatus(opening: Bool) async throws {
        guard endpointOK else { throw ProtocolError.unsupported }
        let previous = latest
        _ = try await channel.request(encoder.query()) {
            !$0.acknowledgement && $0.sequence != previous && $0.hasIdentityReading
        }
    }

    override func apply(_ change: Change) async throws {
        switch change {
        case .noise(let mode):
            if let wire = RoseReport.modes.first(where: { $0.value == mode })?.key {
                try await set(.noise, wire)
            } else if let wire = RoseReport.strengths.first(where: { $0.value == mode })?.key, level != nil {
                if state.noise?.group != .anc || state.noise == .wind { try await set(.noise, 1) }
                try check()
                try await set(.level, wire)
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
        let read: [RoseReport.Field] = field == .level ? [.noise, .level] : [field]
        for attempt in 0..<5 {
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 100 : 400))
            try check()
            let previous = latest
            let sample = try await channel.request(encoder.query(read)) { result in
                !result.acknowledgement && result.sequence != previous && read.allSatisfy { result.values[$0] != nil }
            }
            try check()
            if sample.values[field] == [wire], field != .level || sample.values[.noise] == [1] { return }
        }
        throw ProtocolError.readbackMismatch
    }
}
