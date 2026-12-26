// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class QCYSession: AccessorySession<QCYReport> {
    private typealias Field = QCYReport.Field
    private let reader: (any QCYReader)?
    private let profile: QCYProfile?
    private var enabled = Set<Field>()
    private var modes: [NoiseMode: [UInt8]] = [:]

    init(transport: any EarbudTransport, name: String, catalog: ModelCatalog) {
        let device = QCYProfile.named(name)
        reader = transport as? any QCYReader
        profile = device
        let channel = ControlChannel<QCYReport>(transport: transport, timeout: 1.5, decode: { data in
            guard device == .melo, let report = QCYReport(data, profile: .melo) else { return [] }
            return [report]
        }, reset: {})
        super.init(channel: channel, name: name, catalog: catalog, family: .qcy)
    }

    override func readStatus(opening: Bool) async throws {
        guard let profile, let reader, reader.qcyProfile == profile, reader.serviceUUID == QCYProfile.service else {
            throw ProtocolError.unsupported
        }
        if state.firmware == nil, profile == .crossky {
            state.firmware = QCYProfile.firmware(try await reader.readQCY(.firmware))
            if state.firmware != nil { state.observedQueries.insert(Command.firmware) }
        }
        try check()
        state.batteries = try profile.battery(await reader.readQCY(.battery))
        try check()
        if state.batteries.isEmpty { state.observedQueries.remove(Command.battery) }
        else { state.observedQueries.insert(Command.battery) }
        switch profile {
        case .crossky:
            _ = try await readCrossky(reader)
        case .melo:
            for field: Field in [.noise, .game] where opening || enabled.contains(field) {
                do {
                    _ = try await readMelo(field, probing: opening)
                    enabled.insert(field)
                } catch ProtocolError.timeout where opening {
                    // The first probe is optional. Never reuse a timed-out key;
                    // there is no sequence number on this protocol.
                    try check()
                }
            }
        }
    }

    private func readCrossky(_ reader: any QCYReader) async throws -> QCYReport? {
        let data = try await reader.readQCY(.status)
        try check()
        // 1002 is a complete snapshot. Do not keep stale options when a
        // subsequent report omits a tag or the accessory stops reporting it.
        state.switches.removeAll()
        state.promptVolume = nil
        state.observedQueries.remove(Command.switches)
        let report = QCYReport(data, profile: .crossky)
        report?.update(&state)
        enabled = Set(report?.fields.keys.map { $0 } ?? [])
        return report
    }

    private func readMelo(_ field: Field, probing: Bool = false) async throws -> QCYReport {
        let report = try await channel.request(field.query, retireOnTimeout: !probing) { $0.fields[field] != nil }
        try check()
        report.update(&state, only: field)
        if field == .noise, let mode = state.noise, let value = report.fields[.noise] { modes[mode] = value }
        return report
    }

    override func apply(_ change: Change) async throws {
        guard let profile, let reader, reader.qcyProfile == profile else { throw ProtocolError.unsupported }
        let field: Field, bytes: [UInt8]
        switch change {
        case .noise(let mode):
            guard profile == .melo,
                  let value = modes[mode] ?? model?.noiseOptions.first(where: { $0.mode == mode })?.writeBytes
            else { throw ProtocolError.unsupported }
            field = .noise; bytes = value
        case .prompt(let level):
            field = .prompt; bytes = [level, 16]
        case .toggle(let feature, let on) where feature.switchID == 6:
            field = .game; bytes = [on ? 1 : 2]
        case .toggle(let feature, let on) where feature.switchID == 0x1B:
            field = .spatial; bytes = [on ? 1 : 0]
        default: throw ProtocolError.unsupported
        }
        guard enabled.contains(field) else { throw ProtocolError.unsupported }
        try await channel.send(QCYReport.encode(field, bytes, profile: profile))
        // An immediate read can still contain the previous value. Only retry
        // the independent read, never repeat a setting write.
        for delay in [80, 170, 320, 480] {
            try await Task.sleep(for: .milliseconds(delay))
            try check()
            let reply: QCYReport?
            switch profile {
            case .crossky: reply = try await readCrossky(reader)
            case .melo: reply = try await readMelo(field)
            }
            if reply?.fields[field] == bytes { return }
        }
        onChange?()
        throw ProtocolError.readbackMismatch
    }
}
