import Foundation
import CoreBluetooth
import HeyBudsProtocol

/// Exact control endpoints only. Fast Pair, OTA and arbitrary writable services
/// are never candidates for a control session.
public struct BLEControlProfile:Sendable {
    public let service:String
    public let write:String
    public let notify:String
    public let bmapSegmentation:Bool
    public static let oppo=BLEControlProfile(service:"0000079A-D102-11E1-9B23-00025B00A5A5",write:"0100079A-D102-11E1-9B23-00025B00A5A5",notify:"0200079A-D102-11E1-9B23-00025B00A5A5",bmapSegmentation:false)
    public static let vivoTWS5=BLEControlProfile(service:"00001100-D102-11E1-9B23-00025B00A5A5",write:"00001101-D102-11E1-9B23-00025B00A5A5",notify:"00001102-D102-11E1-9B23-00025B00A5A5",bmapSegmentation:false)
    public static let baseus=BLEControlProfile(service:BaseusProfile.service,write:BaseusProfile.write,notify:BaseusProfile.notify,bmapSegmentation:false)
    public static let jbl=BLEControlProfile(service:JBLProfile.service,write:JBLProfile.write,notify:JBLProfile.notify,bmapSegmentation:false)
    public static let xiaomi=BLEControlProfile(service:XiaomiProfile.bleService,write:XiaomiProfile.bleWrite,notify:XiaomiProfile.bleNotify,bmapSegmentation:false)
    public static let bose=BLEControlProfile(service:"0000FEBE-0000-1000-8000-00805F9B34FB",write:"C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",notify:"C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",bmapSegmentation:true)
}

@MainActor public final class BLETransport: NSObject, StandardReader, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    public var onEvent: ((TransportEvent) -> Void)?
    public let label="BLE GATT"
    private let targetName: String
    private let profile:BLEControlProfile
    public var serviceUUID: String? { profile.service }
    private let pinnedPeer: String?
    private var standardCharacteristic: CBCharacteristic?
    private var reading: AsyncExchange<Data>?
    private var includeBattery = false
    private var batteryLevel: CBCharacteristic?
    private var batteryRead: AsyncExchange<Data>?
    private var bmapCodec=BoseGATTCodec()
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var opening: CheckedContinuation<Void,Error>?
    private var writing: TransportWrite?
    private let sendGate=RequestGate()
    private var writeCapacity=BLEWriteCapacity()
    private var timeout: Task<Void,Never>?
    private var closing=false
    public init(name: String,profile:BLEControlProfile = .oppo, pinnedPeer: String? = nil) {
        targetName=name;self.profile=profile;self.pinnedPeer=pinnedPeer;super.init()
    }
    public func open() async throws {
        try Task.checkCancellation()
        guard opening == nil, peripheral == nil else { throw TransportFailure.unavailable("BLE control channel already opening or connected") }
        closing=false;bmapCodec.reset()
        writeCapacity=BLEWriteCapacity()
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                opening=continuation
                central=CBCentralManager(delegate:self,queue:.main)
                timeout=Task { [weak self] in
                    try? await Task.sleep(for:.seconds(12)); guard !Task.isCancelled else { return }
                    self?.fail(TransportFailure.unavailable("BLE control service discovery timed out"))
                }
            }
        }, onCancel: { Task { @MainActor [weak self] in self?.close() } })
    }
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !closing,central === self.central else { return }
        switch central.state {
        case .poweredOn:
            if let pinnedPeer {
                guard let match = AttachedBLE.lookup(targetName, central: central), match.key == pinnedPeer,
                      match.services.contains(where: { $0.uuid == profile.service }) else {
                    fail(ProtocolError.disconnected); return
                }
                let peers = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: profile.service)])
                    .filter { AttachedBLE.digest($0.identifier) == pinnedPeer }
                guard peers.count == 1, let device = peers.first else { fail(ProtocolError.disconnected); return }
                includeBattery = match.services.contains(.battery) &&
                    (profile.service == LocalService.volume.uuid || profile.service == JBLProfile.service)
                attach(device)
                return
            }
            let connected=central.retrieveConnectedPeripherals(withServices:[CBUUID(string:profile.service)])
                .filter { matches($0.name) }
            if connected.count == 1 { attach(connected[0]) }
            else if connected.count > 1 { fail(TransportFailure.unavailable("Several BLE devices have the same name")) }
            else { central.scanForPeripherals(withServices:[CBUUID(string:profile.service)],options:[CBCentralManagerScanOptionAllowDuplicatesKey:false]) }
        case .unauthorized: fail(TransportFailure.unavailable("Bluetooth permission denied. Allow HeyBuds in System Settings → Privacy & Security → Bluetooth."))
        case .poweredOff: fail(TransportFailure.unavailable("Bluetooth is turned off"))
        case .unsupported: fail(TransportFailure.unavailable("Bluetooth Low Energy is unavailable"))
        case .resetting:
            if writeCharacteristic != nil { fail(TransportFailure.unavailable("Bluetooth controller is resetting")) }
        default: break
        }
    }
    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard pinnedPeer == nil, !closing,central === self.central else { return }
        let name=peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard matches(name), self.peripheral == nil else { return }
        attach(peripheral)
    }
    private func matches(_ name:String?) -> Bool {
        guard let name else { return false }
        if name.caseInsensitiveCompare(targetName) == .orderedSame { return true }
        guard profile.service == JBLProfile.service,let target=JBLProfile.named(targetName),target.usesBLE else { return false }
        return JBLProfile.named(name) == target
    }
    private func attach(_ device: CBPeripheral) {
        guard !closing, peripheral == nil else { return }
        central.stopScan(); peripheral=device; device.delegate=self; central.connect(device)
    }
    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !closing,central === self.central, peripheral === self.peripheral else { return }
        var ids = [CBUUID(string:profile.service)]
        if includeBattery { ids.append(CBUUID(string: LocalService.battery.uuid)) }
        peripheral.discoverServices(ids)
    }
    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard !closing,central === self.central,peripheral === self.peripheral else { return }
        fail(error ?? ProtocolError.disconnected)
    }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central,peripheral === self.peripheral, !closing else { return }
        fail(error ?? ProtocolError.disconnected)
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !closing, peripheral === self.peripheral else { return }
        let matches = peripheral.services?.filter { $0.uuid == CBUUID(string:profile.service) } ?? []
        guard error == nil, let service=matches.first, pinnedPeer == nil || matches.count == 1 else {
            fail(error ?? TransportFailure.unavailable("BLE control service unavailable")); return
        }
        if includeBattery {
            let batteries = peripheral.services?.filter { $0.uuid == CBUUID(string: LocalService.battery.uuid) } ?? []
            if batteries.count == 1, let battery = batteries.first {
                peripheral.discoverCharacteristics([CBUUID(string: BLEControlProfile.battery.notify)], for: battery)
            }
        }
        peripheral.discoverCharacteristics([profile.write, profile.notify].filter { !$0.isEmpty }.map(CBUUID.init(string:)), for:service)
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !closing, peripheral === self.peripheral else { return }
        if includeBattery, service.uuid == CBUUID(string: LocalService.battery.uuid) {
            let levels = service.characteristics?.filter { $0.uuid == CBUUID(string: BLEControlProfile.battery.notify) } ?? []
            if error == nil, levels.count == 1, levels.first?.properties.contains(.read) == true { batteryLevel = levels.first }
            return
        }
        guard service.uuid == CBUUID(string: profile.service) else { return }
        if profile.standardRead {
            let items = service.characteristics ?? []
            let values = items.filter { $0.uuid == CBUUID(string: profile.notify) }
            guard error == nil, pinnedPeer != nil, values.count == 1, let value = values.first,
                  value.properties.contains(.read) else { fail(error ?? ProtocolError.unsupported); return }
            if !profile.write.isEmpty {
                let writers = items.filter { $0.uuid == CBUUID(string: profile.write) }
                guard writers.count == 1, let writer = writers.first, writer.properties.contains(.write)
                else { fail(ProtocolError.unsupported); return }
                writeCharacteristic = writer
            }
            standardCharacteristic = value
            timeout?.cancel(); timeout = nil
            let completion = opening; opening = nil; completion?.resume()
            return
        }
        guard error == nil, let write=service.characteristics?.first(where:{$0.uuid == CBUUID(string:profile.write)}),
              let notify=service.characteristics?.first(where:{$0.uuid == CBUUID(string:profile.notify)}),
              write.properties.contains(.writeWithoutResponse) || write.properties.contains(.write),
              notify.properties.contains(.notify) || notify.properties.contains(.indicate) else {
            fail(error ?? TransportFailure.unavailable("BLE control characteristics unavailable")); return
        }
        writeCharacteristic=write
        peripheral.setNotifyValue(true,for:notify)
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !closing, peripheral === self.peripheral else { return }
        guard characteristic.uuid == CBUUID(string:profile.notify) else { return }
        guard error == nil, characteristic.isNotifying else { fail(error ?? ProtocolError.disconnected); return }
        timeout?.cancel(); timeout=nil
        let c=opening; opening=nil; c?.resume()
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic === batteryLevel {
            guard !closing, peripheral === self.peripheral else { return }
            if let error { batteryRead?.receive(.failure(error)) }
            else if let data = characteristic.value { batteryRead?.receive(.success(data)) }
            else { batteryRead?.receive(.failure(ProtocolError.invalidPayload)) }
            return
        }
        if profile.standardRead {
            guard !closing, peripheral === self.peripheral, characteristic === standardCharacteristic else { return }
            if let error { reading?.receive(.failure(error)) }
            else if let data = characteristic.value { reading?.receive(.success(data)) }
            else { reading?.receive(.failure(ProtocolError.invalidPayload)) }
            return
        }
        guard !closing, peripheral === self.peripheral, characteristic.uuid == CBUUID(string:profile.notify),
              error == nil, let data=characteristic.value else { return }
        if profile.bmapSegmentation { if let frame=bmapCodec.feed(data) { onEvent?(.data(frame)) } }
        else { onEvent?(.data(data)) }
    }
    func additionalBattery() async -> BatteryReading? {
        guard let peripheral, let batteryLevel, batteryRead == nil, !closing, peripheral.state == .connected else { return nil }
        let exchange = AsyncExchange<Data>()
        batteryRead = exchange
        defer { if batteryRead === exchange { batteryRead = nil } }
        do {
            let data = try await exchange.run(timeout: 1.5, timeoutError: TransportFailure.timedOut, abortSend: {}, send: {
                peripheral.readValue(for: batteryLevel)
            })
            guard data.count == 1, let level = data.first, level <= 100 else { return nil }
            return BatteryReading(percent: Int(level))
        } catch {
            // The optional service must never retire the primary control link.
            if batteryRead === exchange { self.batteryLevel = nil }
            return nil
        }
    }
    func readStandardValue() async throws -> Data {
        guard let peripheral, let value = standardCharacteristic, !closing, peripheral.state == .connected,
              reading == nil else { throw ProtocolError.disconnected }
        let exchange = AsyncExchange<Data>()
        reading = exchange
        defer { if reading === exchange { reading = nil } }
        do {
            return try await exchange.run(timeout: 2, timeoutError: TransportFailure.timedOut, abortSend: {}, send: {
                peripheral.readValue(for: value)
            })
        } catch {
            // CoreBluetooth does not identify reads in its callback. Never let
            // a delayed callback fulfill a later request after timeout.
            if reading === exchange { fail(error) }
            throw error
        }
    }
    public func send(_ bytes: Data) async throws {
        if profile.standardRead {
            guard profile.service == LocalService.volume.uuid, bytes.count == 2,
                  bytes.first == 5 || bytes.first == 6 else { throw ProtocolError.unsupported }
        }
        guard let peripheral, let write=writeCharacteristic, !closing, peripheral.state == .connected else { throw ProtocolError.disconnected }
        let capacity=writeCapacity
        try await sendGate.acquire()
        defer { sendGate.release() }
        guard capacity === writeCapacity, !closing, peripheral.state == .connected else { throw ProtocolError.disconnected }
        let type: CBCharacteristicWriteType=(!profile.standardRead && write.properties.contains(.writeWithoutResponse)) ? .withoutResponse : .withResponse
        let mtu=peripheral.maximumWriteValueLength(for:type)
        guard mtu > 0 else { throw ProtocolError.disconnected }
        let fragments:[Data]
        if profile.service == BLEControlProfile.vivoTWS5.service && bytes.count > mtu { throw ProtocolError.invalidPayload }
        if profile.bmapSegmentation { fragments=try BoseGATTCodec.encode(bytes,maximumWriteLength:mtu) }
        else { fragments=stride(from:0,to:bytes.count,by:mtu).map { bytes.subdata(in:$0..<min($0+mtu,bytes.count)) } }
        for fragment in fragments {
            try Task.checkCancellation()
            guard !closing,capacity === writeCapacity,peripheral.state == .connected else { throw ProtocolError.disconnected }
            if type == .withoutResponse {
                try await capacity.send(canSend:{ peripheral.canSendWriteWithoutResponse }) {
                    guard peripheral.state == .connected else { throw ProtocolError.disconnected }
                    peripheral.writeValue(fragment,for:write,type:type)
                }
            } else {
                let completion=TransportWrite()
                defer { if writing === completion { writing=nil } }
                try await completion.wait(abort:{ [weak self] error in
                    guard let self, self.writeCapacity === capacity else { return }
                    self.fail(error)
                },start:{
                    guard !closing, capacity === writeCapacity, peripheral.state == .connected else {
                        completion.finish(.failure(ProtocolError.disconnected)); return
                    }
                    writing=completion
                    peripheral.writeValue(fragment,for:write,type:type)
                })
                guard !closing,capacity === writeCapacity else { throw ProtocolError.disconnected }
            }
        }
    }
    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard !closing, peripheral === self.peripheral else { return }
        writeCapacity.signal()
    }
    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !closing,peripheral === self.peripheral,characteristic === writeCharacteristic else { return }
        if let error { writing?.finish(.failure(error)) } else { writing?.finish(.success(())) }
    }
    private func fail(_ error: Error) {
        let wasReady=opening == nil && (writeCharacteristic != nil || standardCharacteristic != nil) && !closing
        let o=opening; opening=nil; o?.resume(throwing:error)
        let w=writing; writing=nil; w?.finish(.failure(error))
        close()
        if wasReady { onEvent?(.closed(error.localizedDescription)) }
    }
    public func close() {
        closing=true; timeout?.cancel(); timeout=nil; central?.stopScan()
        standardCharacteristic = nil
        reading?.cancel(); reading = nil
        includeBattery = false; batteryLevel = nil
        batteryRead?.cancel(); batteryRead = nil
        writeCapacity.close()
        if let peripheral { peripheral.delegate=nil; central?.cancelPeripheralConnection(peripheral) }
        peripheral=nil; writeCharacteristic=nil;bmapCodec.reset()
        let o=opening; opening=nil; o?.resume(throwing:ProtocolError.disconnected)
        let w=writing; writing=nil; w?.finish(.failure(ProtocolError.disconnected))
    }
}

/// One connection's write-without-response capacity. The transport serializes whole frames.
@MainActor final class BLEWriteCapacity {
    private var pending:TransportWrite?
    private var closed=false

    func send(timeout:Double=5, canSend:() -> Bool, write:() throws -> Void) async throws {
        let deadline=ProcessInfo.processInfo.systemUptime + timeout
        while true {
            try Task.checkCancellation()
            guard !closed else { throw ProtocolError.disconnected }
            if canSend() { try write(); return }
            let remaining=deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw TransportFailure.unavailable("Bluetooth write capacity timed out") }
            let completion=TransportWrite()
            defer { pending=nil }
            try await completion.wait(timeout:remaining,abort:{ _ in },start:{
                pending=completion
                // Capacity or connection state can change while installing the waiter.
                if closed { completion.finish(.failure(ProtocolError.disconnected)) }
                else if canSend() { signal() }
            })
        }
    }

    func signal() { pending?.finish(.success(())) }
    func close() {
        closed=true
        pending?.finish(.failure(ProtocolError.disconnected))
    }
}
