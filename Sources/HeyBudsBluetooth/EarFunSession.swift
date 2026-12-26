// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class EarFunSession: AccessorySession<EarFunReply> {
    private let endpointOK: Bool

    init(transport: EarbudTransport, name: String, catalog: ModelCatalog, timeout: Double = 3) {
        endpointOK = transport.serviceUUID?.uppercased() == EarbudFamily.earfun.serviceUUID
        var codec = EarFunCodec()
        let link = ControlChannel<EarFunReply>(transport: transport, timeout: timeout,
            decode: { codec.feed($0) }, reset: { codec = EarFunCodec() })
        super.init(channel: link, name: name, catalog: catalog, family: .earfun)
    }

    private func read(_ query: EarFunQuery) async throws -> EarFunReply {
        let reply = try await channel.request(query.request) { $0.query == query }
        try check()
        return reply
    }
    override func readStatus(opening: Bool) async throws {
        guard endpointOK else { throw ProtocolError.unsupported }
        var next = DeviceState()
        try await read(.firmware).apply(to: &next)
        for query in EarFunQuery.allCases where query != .firmware {
            let reply = try await read(query)
            // A rejected optional field does not invalidate a separate battery reading.
            try? reply.apply(to: &next)
        }
        guard !next.batteries.isEmpty || next.noise != nil else { throw ProtocolError.invalidPayload }
        state = next
    }
    override func apply(_ change: Change) async throws {
        let query: EarFunQuery, value: UInt8
        switch change {
        case .noise(let mode):
            guard let raw = EarFunReply.modes.first(where: { $0.value == mode })?.key else { throw ProtocolError.unsupported }
            query = .ambient
            value = raw
        case .toggle(FeatureDefinition("game", 6), let enabled):
            query = .game
            value = enabled ? 1 : 0
        default:
            // Multipoint requires restarting the earbuds. Status only.
            throw ProtocolError.unsupported
        }
        try await channel.send(query.change(value))
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(150))
            try check()
            let reply = try await read(query)
            try reply.apply(to: &state)
            onChange?()
            if reply.value == [value] { return }
        }
        throw ProtocolError.readbackMismatch
    }
}
