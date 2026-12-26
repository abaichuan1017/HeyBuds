// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import HeyBudsProtocol

/// A short-lived reader scoped to the visible health page and a verified OPO device.
@Observable @MainActor package final class PostureSession {
    package enum Problem { case unavailable, wearBoth, calibration, history, unconfirmed }
    package private(set) var switches: [UInt8: Bool] = [:]
    package private(set) var calibrated: Bool?
    package private(set) var hours: [Date: PostureDuration] = [:]
    package private(set) var problem: Problem?
    package private(set) var busy = false
    package private(set) var calibrating = false
    package private(set) var active = true
    package let settings: [UInt8]
    @ObservationIgnored private weak var device: DeviceSession?
    @ObservationIgnored private var waiting: AsyncExchange<Void>?
    @ObservationIgnored private var started: UInt16?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var buffer: [Date: PostureDuration] = [:]
    @ObservationIgnored private var pages = 0
    @ObservationIgnored private var since = Date.distantFuture

    init(_ device: DeviceSession, settings: [UInt8]) {
        self.device = device
        self.settings = settings
    }

    package var canCalibrate: Bool {
        active && !busy && calibrated != nil &&
            device?.state.supportedCommands?.isSuperset(of: [PostureCodec.detection, Command.wear]) == true
    }
    package func canChange(_ id: UInt8, to value: Bool) -> Bool {
        guard active, !busy, settings.contains(id), switches[id] != nil,
              device?.canWrite(Command.setSwitch) == true else { return false }
        return !value || (calibrated == true && (id == PostureCodec.monitor || switches[PostureCodec.monitor] == true))
    }
    package func stop() {
        guard active else { return }
        if started == PostureCodec.detection { device?.stopCalibration(self) }
        active = false
        idle?.cancel()
        device?.endPostureRequest(self)
        waiting?.receive(.failure(CancellationError()))
        started = nil
        buffer.removeAll()
        hours.removeAll()
        switches.removeAll()
        calibrated = nil
    }
    private func request(_ command: UInt16, _ payload: [UInt8] = []) async throws -> [UInt8] {
        guard let device, active else { throw ProtocolError.disconnected }
        let response = try await device.requestPosture(self, command, payload: payload)
        guard active else { throw ProtocolError.disconnected }
        return response.payload
    }
    private func readSettings() async throws -> [UInt8: Bool] {
        let bytes = try await request(Command.switches, [UInt8(settings.count)] + settings)
        return try PostureCodec.switches(bytes, allowed: settings)
    }
    private func readCalibration() async throws -> Bool {
        let bytes = try await request(PostureCodec.calibration)
        guard bytes.count >= 2, bytes[0] == 0, bytes[1] < 2 else { throw ProtocolError.invalidPayload }
        return bytes[1] == 1
    }
    package func refresh() async {
        guard active, !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        switches = (try? await readSettings()) ?? [:]
        calibrated = try? await readCalibration()
        guard active else { return }
        if switches.isEmpty || calibrated == nil { problem = .unavailable }
        let calendar = Calendar.current
        guard let first = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())) else { return }
        since = first
        pages = 0
        buffer.removeAll()
        do {
            try await waitForEvent(PostureCodec.history, payload: PostureCodec.since(first), timeout: 10)
            guard active else { return }
            hours = buffer
        } catch {
            hours.removeAll()
            if active { problem = .history }
        }
        buffer.removeAll()
    }
    package func set(_ id: UInt8, enabled: Bool) async {
        guard canChange(id, to: enabled) else { return }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            if enabled {
                calibrated = try await readCalibration()
                guard calibrated == true else { throw ProtocolError.unsupported }
            }
            switches = try await readSettings()
            guard let current = switches[id], !enabled || id == PostureCodec.monitor ||
                switches[PostureCodec.monitor] == true else { throw ProtocolError.unsupported }
            if current != enabled {
                _ = try await request(Command.setSwitch, [id, enabled ? 1 : 0])
                switches = try await readSettings()
                guard switches[id] == enabled else { throw ProtocolError.readbackMismatch }
            }
        } catch {
            switches = [:]
            if active { problem = .unconfirmed }
        }
    }
    package func calibrate() async {
        guard canCalibrate else { return }
        busy = true
        defer { busy = false; calibrating = false }
        problem = nil
        do {
            let payload = try await request(Command.wear)
            var sample = DeviceState()
            sample.apply(.init(command: Command.wear | 0x8000, payload: payload))
            guard payload.count >= 2, payload.count == 2 + Int(payload[1]) * 2,
                  [BatterySlot.left, .right].allSatisfy({ [3, 7].contains(sample.placement[$0] ?? 0) }) else {
                problem = .wearBoth
                return
            }
            calibrating = true
            calibrated = nil
            try await waitForEvent(PostureCodec.detection, payload: [6, 1], timeout: 15)
            calibrated = try await readCalibration()
            if calibrated != true { problem = .calibration }
        } catch {
            guard active else { return }
            problem = .calibration
        }
    }

    // Arm immediately before transport.send, never while queued behind an unrelated command.
    func didBegin(_ command: UInt16, payload: [UInt8]) {
        if command == PostureCodec.history || (command == PostureCodec.detection && payload == [6, 1]) {
            started = command
        }
    }
    private func waitForEvent(_ command: UInt16, payload: [UInt8], timeout: Double) async throws {
        let exchange = AsyncExchange<Void>()
        waiting = exchange
        defer {
            idle?.cancel()
            waiting = nil
            if started == PostureCodec.detection { device?.stopCalibration(self) }
            started = nil
        }
        try await exchange.run(timeout: timeout, timeoutError: ProtocolError.timeout(command), abortSend: {}) {
            [weak self] in
            guard let self else { throw ProtocolError.disconnected }
            _ = try await self.request(command, payload)
        }
    }
    func receive(_ payload: [UInt8]) {
        guard active, let waiting else { return }
        switch (started, payload.first) {
        case (PostureCodec.detection, 1) where payload.count >= 2:
            started = nil
            waiting.receive(payload[1] == 0 ? .success(()) : .failure(ProtocolError.rejected(payload[1])))
        case (PostureCodec.history, 3):
            idle?.cancel()
            do {
                pages += 1
                guard pages <= 176 else { throw ProtocolError.invalidPayload }
                let page = try PostureCodec.page(payload, from: since, through: Date())
                buffer.merge(page) { _, latest in latest }
                guard buffer.count <= 175 else { throw ProtocolError.invalidPayload }
                if payload[1] == 0 { waiting.receive(.success(())); return }
                idle = Task { [weak waiting] in
                    do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    waiting?.receive(.success(()))
                }
            } catch { waiting.receive(.failure(error)) }
        default: break
        }
    }
}
