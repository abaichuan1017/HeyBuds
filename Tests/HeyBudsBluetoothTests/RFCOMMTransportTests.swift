import Foundation
import IOBluetooth
import Testing
@testable import HeyBudsBluetooth
import HeyBudsProtocol

private final class TestService: IOBluetoothSDPServiceRecord {
    var number: BluetoothRFCOMMChannelID = 28
    override func getRFCOMMChannelID(_ id: UnsafeMutablePointer<BluetoothRFCOMMChannelID>!) -> IOReturn {
        id.pointee = number
        return kIOReturnSuccess
    }
}

private final class TestChannel: IOBluetoothRFCOMMChannel {
    var open = false
    var detached = false
    var closeCount = 0
    override func isOpen() -> Bool { open }
    override func setDelegate(_ delegate: Any!) -> IOReturn {
        detached = delegate == nil
        return kIOReturnSuccess
    }
    override func close() -> IOReturn {
        closeCount += 1
        open = false
        return kIOReturnSuccess
    }
}

private final class TestPeer: IOBluetoothDevice {
    let record = TestService()
    let channel = TestChannel()
    var handle: BluetoothConnectionHandle = 57
    var connected = true
    var hasControlService = true
    var identity = "fixture-peer"
    override var addressString: String! { identity }
    var lastUpdate = Date(timeIntervalSince1970: 100)
    var queries = 0
    var opens: [BluetoothRFCOMMChannelID] = []
    var result: IOReturn = kIOReturnSuccess

    override func isConnected() -> Bool { connected }
    override var connectionHandle: BluetoothConnectionHandle { handle }
    override func getLastServicesUpdate() -> Date! { lastUpdate }
    override func performSDPQuery(_ target: Any!) -> IOReturn {
        queries += 1
        return kIOReturnSuccess
    }
    override func getServiceRecord(for uuid: IOBluetoothSDPUUID!) -> IOBluetoothSDPServiceRecord! {
        hasControlService && uuid.isEqual(Discovery.uuid(XiaomiProfile.service)) ? record : nil
    }
    override func openRFCOMMChannelAsync(_ output: AutoreleasingUnsafeMutablePointer<IOBluetoothRFCOMMChannel?>!,
                                         withChannelID id: BluetoothRFCOMMChannelID, delegate: Any!) -> IOReturn {
        opens.append(id)
        output.pointee = channel
        return result
    }
}

@MainActor private func waitForRadio(_ predicate: () -> Bool) async throws {
    // Give the newly queued open task a turn on the same actor before
    // measuring time spent waiting for the mock radio.
    await Task.yield()
    let clock = ContinuousClock()
    let end = clock.now + .seconds(2)
    while !predicate(), clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
    try #require(predicate())
}

@Test @MainActor func redmiQueriesImmediatelyButDoesNotOpenFromAnOldServiceRecord() async throws {
    let peer = TestPeer()
    peer.handle = 0
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
    defer { transport.close() }
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 1 }
    peer.handle = 56
    try await Task.sleep(for: .milliseconds(120))
    #expect(peer.opens.isEmpty)
    peer.record.number = 17
    peer.lastUpdate.addTimeInterval(1)
    try await waitForRadio { !peer.opens.isEmpty }
    #expect(peer.opens == [17])
    transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
    peer.channel.open = true
    transport.rfcommChannelOpenComplete(peer.channel, status: kIOReturnSuccess)
    try await pending.value
    #expect(peer.opens.count == 1 && peer.channel.open)
}

@Test(arguments: [29, 0x76e, 911]) @MainActor
func rejectedOpensRetirePartialChannelsAndKeepTheStatus(status: Int32) async throws {
    let peer = TestPeer()
    if status == 29 { peer.result = status }
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
    defer { transport.close() }
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 1 }
    transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
    if peer.result == kIOReturnSuccess {
        transport.rfcommChannelOpenComplete(nil, status: status)
    }
    await #expect(throws: TransportFailure.rfcommStalled(status: status)) { try await pending.value }
    #expect(peer.opens == [28] && peer.channel.detached && peer.channel.closeCount == 1)
    let late = TestChannel()
    late.open = true
    transport.rfcommChannelOpenComplete(late, status: kIOReturnSuccess)
    #expect(late.detached && !late.open)

    // A new link may legitimately advertise the very same channel number.
    let fresh = TestPeer()
    fresh.handle = 56
    let recovery = try RFCOMMTransport(device: fresh, xiaomi: .redmi8pro)
    defer { recovery.close() }
    let reopened = Task { try await recovery.open() }
    try await waitForRadio { fresh.queries == 1 }
    recovery.sdpQueryComplete(fresh, status: kIOReturnSuccess)
    fresh.channel.open = true
    recovery.rfcommChannelOpenComplete(fresh.channel, status: kIOReturnSuccess)
    try await reopened.value
    #expect(fresh.opens == [28] && fresh.channel.open)
}

@Test @MainActor func redmiRejectsAChangedLinkAndAFalseSuccess() async throws {
    for changeLink in [true, false] {
        let peer = TestPeer()
        let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
        defer { transport.close() }
        let pending = Task { try await transport.open() }
        try await waitForRadio { peer.queries == 1 }
        if changeLink { peer.handle = 56 }
        transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
        if !changeLink { transport.rfcommChannelOpenComplete(nil, status: kIOReturnSuccess) }
        await #expect(throws: TransportFailure.rfcommStalled(status: changeLink ? nil : 0)) { try await pending.value }
        #expect(peer.opens.count == (changeLink ? 0 : 1))
    }
}

@Test @MainActor func redmiTimeoutAndCancellationStopDiscoveryAndRetirePendingOpens() async throws {
    let peer = TestPeer()
    peer.handle = BluetoothConnectionHandle(kBluetoothConnectionHandleNone)
    let waiting = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro, openTimeout: .milliseconds(150))
    await #expect(throws: TransportFailure.rfcommStalled(status: nil)) { try await waiting.open() }
    #expect(peer.queries == 1 && peer.opens.isEmpty)

    peer.handle = 57
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro, openTimeout: .milliseconds(400))
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 2 }
    transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
    await #expect(throws: TransportFailure.rfcommStalled(status: nil)) { try await pending.value }
    #expect(peer.channel.detached && peer.channel.closeCount == 1)

    let cancelled = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
    let attempt = Task { try await cancelled.open() }
    try await waitForRadio { peer.queries == 3 }
    attempt.cancel()
    await #expect(throws: ProtocolError.disconnected) { try await attempt.value }
    cancelled.sdpQueryComplete(peer, status: kIOReturnSuccess)
    #expect(peer.opens == [28])
}

@Test(arguments: [UInt16(0), UInt16(kBluetoothConnectionHandleNone)]) @MainActor
func redmiSuccessfulSDPOpensControlsWithoutAVisibleHandle(handle: UInt16) async throws {
    let peer = TestPeer()
    peer.handle = handle
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro, openTimeout: .seconds(1))
    defer { transport.close() }
    var events: [String] = []
    transport.onDiagnostic = { events.append($0) }
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 1 }
    #expect(peer.opens.isEmpty)
    transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
    #expect(peer.opens == [28])
    peer.channel.open = true
    transport.rfcommChannelOpenComplete(peer.channel, status: kIOReturnSuccess)
    try await pending.value
    #expect(peer.opens == [28] && peer.channel.open)
    #expect(events == ["SDP start, link handle unavailable", "SDP service confirmed",
                       "RFCOMM open requested", "RFCOMM open confirmed"])
}

@Test @MainActor func redmiMatchesTheSDPPeerAndUsesTheUpdatedServiceOnly() async throws {
    let peer = TestPeer()
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro, openTimeout: .seconds(1))
    defer { transport.close() }
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 1 }
    let other = TestPeer()
    other.identity = "different-peer"
    other.record.number = 3
    transport.sdpQueryComplete(other, status: kIOReturnSuccess)
    #expect(peer.opens.isEmpty)
    let callbackPeer = TestPeer()
    callbackPeer.record.number = 17
    transport.sdpQueryComplete(callbackPeer, status: kIOReturnSuccess)
    #expect(peer.opens == [17] && other.opens.isEmpty)
    peer.channel.open = true
    transport.rfcommChannelOpenComplete(peer.channel, status: kIOReturnSuccess)
    try await pending.value
}

@Test @MainActor func redmiMissingOrInvalidServiceNeverOpensAnotherChannel() async throws {
    for absent in [true, false] {
        let peer = TestPeer()
        peer.hasControlService = !absent
        peer.record.number = 0
        let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro, openTimeout: .seconds(1))
        defer { transport.close() }
        let pending = Task { try await transport.open() }
        try await waitForRadio { peer.queries == 1 }
        transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
        await #expect(throws: TransportFailure.rfcommStalled(status: nil)) { try await pending.value }
        #expect(peer.opens.isEmpty)
    }
}

@Test @MainActor func redmiNewServiceWithoutTimestampOrCallbackOpensOnlyOnce() async throws {
    let peer = TestPeer()
    peer.handle = 0
    peer.connected = false
    peer.hasControlService = false
    let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
    defer { transport.close() }
    let pending = Task { try await transport.open() }
    try await waitForRadio { peer.queries == 1 }
    peer.hasControlService = true
    peer.connected = true
    try await waitForRadio { !peer.opens.isEmpty }
    transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
    peer.channel.open = true
    transport.rfcommChannelOpenComplete(peer.channel, status: kIOReturnSuccess)
    try await pending.value
    #expect(peer.opens == [28])
}

@Test @MainActor func redmiRejectsLinkReplacementDuringOpenAndFailedServiceQuery() async throws {
    for failedQuery in [true, false] {
        let peer = TestPeer()
        let transport = try RFCOMMTransport(device: peer, xiaomi: .redmi8pro)
        defer { transport.close() }
        let pending = Task { try await transport.open() }
        try await waitForRadio { peer.queries == 1 }
        if failedQuery {
            transport.sdpQueryComplete(peer, status: 911)
            await #expect(throws: TransportFailure.rfcommStalled(status: 911)) { try await pending.value }
            #expect(peer.opens.isEmpty)
        } else {
            transport.sdpQueryComplete(peer, status: kIOReturnSuccess)
            peer.handle = 92
            peer.channel.open = true
            transport.rfcommChannelOpenComplete(peer.channel, status: kIOReturnSuccess)
            await #expect(throws: TransportFailure.rfcommStalled(status: 0)) { try await pending.value }
            #expect(peer.opens == [28] && !peer.channel.open)
        }
    }
}
