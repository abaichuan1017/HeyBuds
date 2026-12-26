// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

/// Only used behind LocalSession. A sample must come from the requested read,
/// not from a successful transport write or a previously cached field.
@MainActor protocol LocalLink: AnyObject {
    var state: DeviceState { get }
    var reversibleListening: Bool { get }
    var onChange: (() -> Void)? { get set }
    var onClose: ((String?) -> Void)? { get set }
    func open() async throws
    func close()
    func readStatus(initial: Bool) async throws
    func sample(_ key: LocalControl) async throws -> LocalValue
    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome
}

extension LocalLink {
    var reversibleListening: Bool { true }
    func sample(_ key: LocalControl) async throws -> LocalValue { throw ProtocolError.unsupported }
    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome { throw ProtocolError.unsupported }
}

@MainActor final class FastPairLink: LocalLink {
    var onChange: (() -> Void)?
    var onClose: ((String?) -> Void)?
    private(set) var state = DeviceState()
    private let channel: ControlChannel<FastPairStatus>

    init(transport: EarbudTransport) {
        var decoder = FastPairStatusCodec()
        channel = ControlChannel(transport: transport, decode: { decoder.feed($0) }, reset: { decoder = .init() })
        channel.onMessage = { [weak self] value in
            guard let self else { return }
            value.apply(to: &self.state)
            self.onChange?()
        }
        channel.onClose = { [weak self] reason in self?.close(); self?.onClose?(reason) }
    }

    func open() async throws { try await channel.open() }

    func readStatus(initial: Bool) async throws {
        // GET is unauthenticated. SET requires an account key and is never sent.
        do {
            _ = try await channel.request(FastPairStatus.requestNoise, timeout: 1.5, retireOnTimeout: false) {
                if case .noise = $0 { return true }
                return false
            }
        } catch ProtocolError.timeout(_) {
            state.noise = nil
            state.observedQueries.remove(Command.noise)
            if state.batteries.isEmpty && state.firmware == nil { throw ProtocolError.unsupported }
        }
    }

    func close() { channel.close(); state = DeviceState() }
}

/// Standard GATT Battery Level and Volume State. No audio input/microphone
/// control, arbitrary characteristic access, or inferred charging state.
@MainActor final class StandardLink: LocalLink {
    private let transport: any StandardReader
    private var sampleCounter: UInt8?
    private var live = false
    private(set) var state = DeviceState()
    var onChange: (() -> Void)?
    var onClose: ((String?) -> Void)?

    init(transport: any StandardReader) {
        self.transport = transport
        transport.onEvent = { [weak self] event in
            guard let self, self.live, case let .closed(reason) = event else { return }
            self.close()
            self.onClose?(reason)
        }
    }

    func open() async throws {
        live = true
        try await transport.open()
    }
    func close() {
        live = false
        transport.close()
        state = DeviceState()
        sampleCounter = nil
    }
    func readStatus(initial: Bool) async throws {
        guard live else { throw ProtocolError.disconnected }
        guard transport.serviceUUID == LocalService.battery.uuid else { return }
        state.batteries.removeAll()
        state.observedQueries.remove(Command.battery)
        let bytes = try await transport.readStandardValue()
        guard live, bytes.count == 1, let level = bytes.first, level <= 100 else { throw ProtocolError.invalidPayload }
        state.batteries[.left] = BatteryReading(percent: Int(level))
        state.observedQueries.insert(Command.battery)
        onChange?()
    }
    func sample(_ key: LocalControl) async throws -> LocalValue {
        guard live, transport.serviceUUID == LocalService.volume.uuid, key == .mute, let id = key.feature?.switchID
        else { throw ProtocolError.unsupported }
        sampleCounter = nil
        let bytes = Array(try await transport.readStandardValue())
        guard live, bytes.count == 3, bytes[1] <= 1 else { throw ProtocolError.invalidPayload }
        state.switches[id] = bytes[1] == 1
        state.observedQueries.insert(Command.switches)
        sampleCounter = bytes[2]
        onChange?()
        return .flag(bytes[1] == 1)
    }
    func apply(_ key: LocalControl, _ value: LocalValue) async throws -> WriteOutcome {
        guard live, transport.serviceUUID == LocalService.volume.uuid, key == .mute, case .flag(let mute) = value,
              let counter = sampleCounter, key.value(in: state) == .flag(!mute) else { throw ProtocolError.unsupported }
        sampleCounter = nil
        try await transport.send(Data([mute ? 0x06 : 0x05, counter]))
        guard try await sample(key) == value, sampleCounter == counter &+ 1 else { throw ProtocolError.readbackMismatch }
        return .confirmed
    }
}
