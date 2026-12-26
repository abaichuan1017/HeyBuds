// IOBluetooth lifecycle informed by Realme TWS Mac Controller (MIT).
// Rewritten to own asynchronous buffers through write completion and cancel sessions.
import Foundation
import IOBluetooth
import HeyBudsProtocol

@MainActor public final class RFCOMMTransport: NSObject, EarbudTransport, @preconcurrency IOBluetoothRFCOMMChannelDelegate, @preconcurrency IOBluetoothDeviceAsyncCallbacks {
    public var onEvent: ((TransportEvent) -> Void)?
    public let label="RFCOMM"
    private let device: IOBluetoothDevice
    public let serviceUUID:String?
    private var soundcoreService=false
    private var alternativeServices:[String]=[]
    private var modelChannel:BluetoothRFCOMMChannelID?
    private var channel: IOBluetoothRFCOMMChannel?
    private var opening: CheckedContinuation<Void,Error>?
    private var writing: TransportWrite?
    private var writeSequence:UInt=0
    private var writeRefcon:UnsafeMutableRawPointer?
    private var writeBuffer: NSData?
    private var timeout: Task<Void,Never>?
    private var discoveryTask: Task<Void, Never>?
    private var channelOpening=false
    private var isClosing=false
    private var xiaomiProfile: XiaomiProfile?
    package var onDiagnostic: ((String) -> Void)?
    private var discoveryHandle: BluetoothConnectionHandle?
    private var openTimeout: Duration = .seconds(10)

    public init(address: String,serviceUUID:String?="0000079A-D102-11E1-9B23-00025B00A5A5") throws {
        guard let device=IOBluetoothDevice(addressString:address) else { throw ProtocolError.disconnected }
        self.device=device
        self.serviceUUID=serviceUUID
        super.init()
    }
    public convenience init(address:String,soundcore:SoundcoreProfile) throws {
        try self.init(address:address,serviceUUID:SoundcoreProfile.service)
        soundcoreService=true
    }
    public convenience init(address:String,xiaomi:XiaomiProfile) throws {
        guard let device = IOBluetoothDevice(addressString: address) else { throw ProtocolError.disconnected }
        try self.init(device: device, xiaomi: xiaomi)
    }

    init(device: IOBluetoothDevice, xiaomi: XiaomiProfile, openTimeout: Duration = .seconds(10)) throws {
        guard !xiaomi.systemBatteryOnly, let service = xiaomi.services.first else { throw ProtocolError.unsupported }
        self.device = device
        self.serviceUUID = service
        self.openTimeout = openTimeout
        alternativeServices = Array(xiaomi.services.dropFirst())
        xiaomiProfile = xiaomi
        super.init()
    }
    public convenience init(address:String,bose:BoseProfile) throws {
        try self.init(address:address,serviceUUID:BoseProfile.bmapServiceUUID)
        alternativeServices=bose.rfcommServiceUUIDs.filter { $0 != BoseProfile.bmapServiceUUID }
    }
    public convenience init(address:String,jbl:JBLProfile) throws {
        guard jbl == .tune770 else { throw ProtocolError.unsupported }
        try self.init(address:address,serviceUUID:nil)
        // Exact Tune 770NC channel documented by Xeo23/anc.py; not discovery,
        // a channel scan or fallback. JBLSession requires a valid RACE GET first.
        modelChannel=21
    }
    private func controlRecord(on device: IOBluetoothDevice) -> IOBluetoothSDPServiceRecord? {
        if soundcoreService {
            let candidates=(device.services as? [IOBluetoothSDPServiceRecord] ?? []).filter { record in
                (record.getAttributeDataElement(1)?.getArrayValue() as? [IOBluetoothSDPDataElement] ?? []).contains { element in
                    guard let data=element.getUUIDValue()?.getWithLength(16) else { return false }
                    return SoundcoreProfile.isVendorService(Data(referencing:data))
                }
            }
            if candidates.count == 1 { return candidates[0] }
            if candidates.count > 1 { return nil }
        }
        for service in (serviceUUID.map { [$0] } ?? [])+alternativeServices {
            if let record=device.getServiceRecord(for:Discovery.uuid(service)) { return record }
        }
        // Some SDP caches index the same assigned service by its short UUID.
        if xiaomiProfile?.needsFreshFD2D == true { return device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0xFD2D)) }
        return nil
    }
    public func open() async throws {
        try Task.checkCancellation()
        guard opening == nil, channel == nil else { throw TransportFailure.unavailable("Control channel already opening") }
        isClosing = false
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                opening = continuation
                timeout = Task { [weak self, openTimeout] in
                    do { try await Task.sleep(for: openTimeout) } catch { return }
                    guard let self, self.opening != nil else { return }
                    self.onDiagnostic?(self.channelOpening ? "RFCOMM open timed out" : "SDP discovery timed out")
                    // Buds 4 Pro can be occupied by the companion app on a second device.
                    let failure = self.xiaomiProfile == .buds4pro
                        ? TransportFailure.timedOut : self.openFailure("Control service connection timed out")
                    self.failOpen(failure)
                }
                if let modelChannel { openChannel(modelChannel); return }
                discoveryTask = Task { [weak self] in await self?.discoverChannel() }
            }
        }, onCancel: { Task { @MainActor [weak self] in self?.close() } })
    }

    private var liveHandle: BluetoothConnectionHandle? {
        guard device.isConnected() else { return nil }
        let handle = device.connectionHandle
        guard handle != 0, handle != kBluetoothConnectionHandleNone else { return nil }
        return handle
    }

    // Missing handles are inconclusive. Only reject a change between two
    // observable links. SDP can itself establish the baseband connection.
    private func sameLink() -> Bool {
        guard xiaomiProfile?.needsFreshFD2D == true, let current = liveHandle else { return true }
        if let discoveryHandle { return discoveryHandle == current }
        discoveryHandle = current
        return true
    }

    private func channelID(on peer: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        var id: BluetoothRFCOMMChannelID = 0
        guard let record = controlRecord(on: peer),
              record.getRFCOMMChannelID(&id) == kIOReturnSuccess, (1...30).contains(id) else { return nil }
        return id
    }

    private func discoverChannel() async {
        guard !Task.isCancelled, opening != nil else { return }
        let requireRefresh = xiaomiProfile?.needsFreshFD2D == true
        let previousUpdate = requireRefresh ? device.getLastServicesUpdate() : nil
        let previousID = requireRefresh ? channelID(on: device) : nil
        if requireRefresh {
            discoveryHandle = liveHandle
            onDiagnostic?(discoveryHandle == nil ? "SDP start, link handle unavailable" : "SDP start, link handle available")
        }
        let result = device.performSDPQuery(self)
        guard opening != nil, !channelOpening else { return }
        guard result == kIOReturnSuccess else {
            failOpen(openFailure("SDP query failed", status: result))
            return
        }
        // Some systems refresh the cache without delivering the SDP callback.
        // For FD2D-only Pro models, require a new timestamp or a newly advertised FD2D channel.
        for _ in 0..<40 {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            guard opening != nil, !channelOpening, !isClosing else { return }
            guard let id = channelID(on: device) else { continue }
            if requireRefresh, id == previousID {
                guard let updated = device.getLastServicesUpdate(), updated > (previousUpdate ?? .distantPast) else { continue }
            }
            onDiagnostic?("SDP service available from cache")
            openChannel(id)
            return
        }
    }

    @objc public func sdpQueryComplete(_ peer: IOBluetoothDevice!, status: IOReturn) {
        guard let peer, opening != nil, !isClosing, !channelOpening else { return }
        // A callback may use another wrapper for the same classic device.
        if peer !== device {
            guard let address = device.addressString, !address.isEmpty,
                  peer.addressString?.caseInsensitiveCompare(address) == .orderedSame else { return }
        }
        guard status == kIOReturnSuccess else {
            failOpen(openFailure("SDP query failed", status: status))
            return
        }
        guard let id = channelID(on: peer) else {
            failOpen(openFailure("Earbud control service not found"))
            return
        }
        onDiagnostic?("SDP service confirmed")
        openChannel(id)
    }
    @objc public func remoteNameRequestComplete(_ device:IOBluetoothDevice!,status:IOReturn) { }
    @objc public func connectionComplete(_ device:IOBluetoothDevice!,status:IOReturn) { }

    private func openFailure(_ message: String, status: IOReturn? = nil) -> TransportFailure {
        // bluetoothd can report "already connected" as 29 or 0x76e. A failed
        // Redmi open can also return no channel and no actionable status at all.
        onDiagnostic?(message)
        if xiaomiProfile == .redmi8pro || status == 29 || status == 0x76e || status == 911 {
            return .rfcommStalled(status: status)
        }
        guard let status, status != kIOReturnSuccess else { return .unavailable(message) }
        return .unavailable("\(message) (\(status))")
    }

    private func openChannel(_ id: BluetoothRFCOMMChannelID) {
        guard !channelOpening, opening != nil, !isClosing else { return }
        guard sameLink() else {
            failOpen(openFailure("Bluetooth link changed during SDP"))
            return
        }
        discoveryTask?.cancel()
        discoveryTask = nil
        channelOpening = true
        var opened: IOBluetoothRFCOMMChannel?
        onDiagnostic?("RFCOMM open requested")
        let result = device.openRFCOMMChannelAsync(&opened, withChannelID: id, delegate: self)
        // A delegate may have completed the open inline.
        guard opening != nil else {
            if opened !== channel { retire(opened) }
            return
        }
        channel = opened
        if result != kIOReturnSuccess || opened == nil {
            failOpen(openFailure("RFCOMM open failed", status: result))
        }
    }

    public func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard !isClosing, opening != nil, channelOpening else {
            if channel !== self.channel { retire(channel) }
            return
        }
        guard self.channel == nil || channel == nil || channel === self.channel else {
            retire(channel)
            return
        }
        if let channel { self.channel = channel }
        guard error == kIOReturnSuccess, let channel, channel.isOpen(), sameLink() else {
            failOpen(openFailure("RFCOMM connection failed", status: error))
            return
        }
        onDiagnostic?("RFCOMM open confirmed")
        finishOpening()?.resume()
    }

    private func finishOpening() -> CheckedContinuation<Void, Error>? {
        let pending = opening
        opening = nil
        timeout?.cancel()
        timeout = nil
        discoveryTask?.cancel()
        discoveryTask = nil
        discoveryHandle = nil
        channelOpening = false
        return pending
    }

    private func retire(_ channel: IOBluetoothRFCOMMChannel?) {
        channel?.setDelegate(nil)
        channel?.close()
    }

    private func failOpen(_ error: Error) {
        let pending = finishOpening()
        let stale = channel
        channel = nil
        retire(stale)
        pending?.resume(throwing: error)
    }
    public func send(_ bytes: Data) async throws {
        guard let channel, channel.isOpen(), !isClosing else { throw ProtocolError.disconnected }
        guard writing == nil else { throw TransportFailure.unavailable("Concurrent RFCOMM write") }
        let mtu=max(1,Int(channel.getMTU()))
        for start in stride(from:0,to:bytes.count,by:mtu) {
            try Task.checkCancellation()
            let fragment=bytes.subdata(in:start..<min(bytes.count,start+mtu)) as NSData
            let write=TransportWrite()
            writeSequence = writeSequence == UInt.max ? 1 : writeSequence+1
            let refcon=UnsafeMutableRawPointer(bitPattern:writeSequence)
            writing=write;writeBuffer=fragment;writeRefcon=refcon
            defer { if writing === write { writing=nil;writeBuffer=nil;writeRefcon=nil } }
            try await write.wait(abort:{ [weak self] error in
                self?.close();self?.onEvent?(.closed(error.localizedDescription))
            },start:{
                let result=channel.writeAsync(UnsafeMutableRawPointer(mutating:fragment.bytes),length:UInt16(fragment.length),refcon:refcon)
                if result != kIOReturnSuccess {
                    write.finish(.failure(TransportFailure.unavailable("RFCOMM write failed (\(result))")))
                }
            })
            guard !isClosing, channel === self.channel else { throw ProtocolError.disconnected }
        }
    }
    public func rfcommChannelWriteComplete(_ channel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn) {
        guard !isClosing,channel === self.channel,refcon == writeRefcon else { return }
        if error == kIOReturnSuccess { writing?.finish(.success(())) }
        else { writing?.finish(.failure(TransportFailure.unavailable("RFCOMM write completion failed (\(error))"))) }
    }
    public func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard !isClosing, channel === self.channel, let pointer, length > 0 else { return }
        onEvent?(.data(Data(bytes:pointer,count:length)))
    }
    public func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        guard let channel, channel === self.channel else { return }
        self.channel = nil
        channel.setDelegate(nil)
        if opening != nil {
            failOpen(openFailure("RFCOMM closed during connection"))
            return
        }
        close(); onEvent?(.closed(nil))
    }
    public func close() {
        isClosing = true
        failOpen(ProtocolError.disconnected)
        let w=writing; writing=nil; w?.finish(.failure(ProtocolError.disconnected))
        writeBuffer=nil;writeRefcon=nil
    }
}
