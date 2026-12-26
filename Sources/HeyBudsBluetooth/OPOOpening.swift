// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

/// OPOv1 time requests and responses follow QuickBuds OPPO-PROTOCOL §11.
/// Preserve the original BLE pacing unless the headset identifies both steps.
@MainActor final class OPOOpening {
    private let signal = RefreshDeadline()
    private var request: UInt8?
    private var capabilities: OPOFrame?
    private var helloSent = false
    private var timeSent = false
    private var cancelled = false

    static func isTimeRequest(_ frame: OPOFrame) -> Bool {
        frame.command == 0x0500 && (frame.payload.isEmpty || frame.payload == [0, 0, 0, 0])
    }

    static func reply(sequence: UInt8, now: Date = Date()) throws -> Data {
        let seconds = UInt32(clamping: Int64(now.timeIntervalSince1970))
        let payload = [UInt8(0)] + (0..<4).map { UInt8(truncatingIfNeeded: seconds >> (8 * $0)) }
        return try OPOFrameCodec.encode(OPOFrame(command: 0x8500, sequence: sequence, payload: payload))
    }

    func consume(_ frame: OPOFrame) -> Bool {
        guard helloSent, !cancelled else { return false }
        if frame.command == 0x8100, frame.sequence == 1 {
            if capabilities == nil, (2...10).contains(frame.payload.count), CapabilityBitmap.decode(frame.payload) != nil {
                capabilities = frame
                if request != nil { signal.wake() }
            }
        } else if Self.isTimeRequest(frame) {
            if !timeSent, request == nil { request = frame.sequence; signal.wake() }
        } else { return false }
        return true
    }

    func start(on transport: EarbudTransport) async throws -> OPOFrame? {
        try await transport.sendRequest(Data([0xAA,7,0,0,0,1,1,0,0,0x12])) {
            guard !cancelled else { throw ProtocolError.disconnected }
            helloSent = true
        }
        if request == nil && !cancelled { try await signal.wait(2) }
        try Task.checkCancellation()
        guard !cancelled else { throw ProtocolError.disconnected }
        // Legacy BLE devices use the original second slot without a request.
        timeSent = true
        try await transport.send(Self.reply(sequence: request ?? 2))
        if !cancelled && (request == nil || capabilities == nil) { try await signal.wait(1.6) }
        try Task.checkCancellation()
        guard !cancelled else { throw ProtocolError.disconnected }
        return request == nil ? nil : capabilities
    }

    func cancel() { cancelled = true; signal.wake() }
}
