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

@MainActor public final class BLETransport: NSObject, StandardReader, QCYReader, BLESubmitting, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    public var onEvent: ((TransportEvent) -> Void)?
    public let label="BLE GATT"
    private let targetName: String
    private let profile:BLEControlProfile
    public var serviceUUID: String? { profile.service }
    private let pinnedPeer: String?
    private var candidates: BLECandidates
    private var selectedPeripheral: CBPeripheral?
    private var settle: Task<Void, Never>?
    private var notifier: CBCharacteristic?
    private var readEndpoints: [QCYRead: CBCharacteristic] = [:]
    var qcyProfile: QCYProfile? { candidates.qcy }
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
        candidates = BLECandidates(name: name, profile: profile)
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
            guard opening != nil, peripheral == nil, !central.isScanning else { return }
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
            let services = [CBUUID(string: profile.service)]
            for peer in central.retrieveConnectedPeripherals(withServices: services) {
                consider(peer, name: peer.name, services: [profile.service])
                if closing { return }
            }
            // C50S advertises FEE8, MeloBuds Pro uses manufacturer data.
            // The scan is bounded by the opening timeout and stops on selection.
            central.scanForPeripherals(withServices: qcyProfile == nil ? services : nil,
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        case .unauthorized: fail(TransportFailure.unavailable("Bluetooth permission denied. Allow HeyBuds in System Settings → Privacy & Security → Bluetooth."))
        case .poweredOff: fail(TransportFailure.unavailable("Bluetooth is turned off"))
        case .unsupported: fail(TransportFailure.unavailable("Bluetooth Low Energy is unavailable"))
        case .resetting:
            if peripheral != nil || settle != nil { fail(TransportFailure.unavailable("Bluetooth controller is resetting")) }
        default: break
        }
    }
    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard pinnedPeer == nil, !closing, central === self.central, self.peripheral == nil, opening != nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        var services: Set<String> = [profile.service] // CoreBluetooth filtered other brands by service.
        if qcyProfile != nil {
            let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
            let data = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
            services = Set((uuids + data.keys).map(\.uuidString))
        }
        consider(peripheral, name: name, services: services,
                 manufacturer: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
    }

    private func consider(_ peer: CBPeripheral, name: String?, services: Set<String>, manufacturer: Data? = nil) {
        let included = candidates.include(peer.identifier, name: name, services: services, manufacturer: manufacturer)
        if candidates.ambiguous || (selectedPeripheral != nil && candidates.unique == nil) {
            fail(TransportFailure.ambiguousPeer); return
        }
        guard included, settle == nil else { return }
        selectedPeripheral = peer
        settle = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(self?.qcyProfile == nil ? 950 : 1500)) } catch { return }
            guard let self, !Task.isCancelled, !self.closing, self.opening != nil,
                  let device = self.selectedPeripheral, device.identifier == self.candidates.unique else { return }
            self.settle = nil
            self.selectedPeripheral = nil
            self.attach(device)
        }
    }

    private func requireUniquePeer(_ peer: CBPeripheral) throws {
        guard central.state == .poweredOn else { throw ProtocolError.disconnected }
        if let pinnedPeer {
            guard AttachedBLE.lookup(targetName, central: central)?.key == pinnedPeer else { throw ProtocolError.disconnected }
        } else {
            let otherPeer = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: profile.service)]).contains {
                $0.identifier != peer.identifier && candidates.conflicts(with: $0.name)
            }
            guard peer.identifier == candidates.unique, !otherPeer else { throw TransportFailure.ambiguousPeer }
        }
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
        guard error == nil, let service=matches.first, matches.count == 1 else {
            fail(error ?? TransportFailure.unavailable("BLE control service unavailable")); return
        }
        if includeBattery {
            let batteries = peripheral.services?.filter { $0.uuid == CBUUID(string: LocalService.battery.uuid) } ?? []
            if batteries.count == 1, let battery = batteries.first {
                peripheral.discoverCharacteristics([CBUUID(string: BLEControlProfile.battery.notify)], for: battery)
            }
        }
        var ids = Set([profile.write, profile.notify].filter { !$0.isEmpty })
        if qcyProfile != nil { ids.formUnion(QCYRead.allCases.map(\.rawValue)) }
        peripheral.discoverCharacteristics(ids.map(CBUUID.init(string:)), for:service)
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
        func endpoint(_ uuid: String) -> CBCharacteristic? {
            let values = service.characteristics?.filter { $0.uuid == CBUUID(string: uuid) } ?? []
            return values.count == 1 ? values.first : nil
        }
        guard error == nil, let write = endpoint(profile.write), let notify = endpoint(profile.notify),
              write.properties.contains(.write) ||
                (profile.service != BaseusProfile.service && write.properties.contains(.writeWithoutResponse)) else {
            fail(error ?? TransportFailure.unavailable("BLE control characteristics unavailable")); return
        }
        writeCharacteristic = write
        if let qcyProfile {
            for key in QCYRead.allCases where (qcyProfile == .crossky || key == .battery) {
                guard let value = endpoint(key.rawValue), value.properties.contains(.read), !value.isNotifying else {
                    fail(ProtocolError.unsupported); return
                }
                readEndpoints[key] = value
            }
            if qcyProfile == .crossky {
                // On C50S only a requested read of 1002 confirms a write.
                // Subscribing would make read callbacks indistinguishable from pushes.
                timeout?.cancel(); timeout = nil
                let completion = opening; opening = nil; completion?.resume()
                return
            }
        }
        guard notify.properties.contains(.notify) || notify.properties.contains(.indicate) else {
            fail(ProtocolError.unsupported); return
        }
        notifier = notify
        peripheral.setNotifyValue(true,for:notify)
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !closing, peripheral === self.peripheral else { return }
        guard characteristic === notifier else { return }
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
        if profile.standardRead || characteristic === standardCharacteristic {
            guard !closing, peripheral === self.peripheral, characteristic === standardCharacteristic else { return }
            if qcyProfile != nil, characteristic.isNotifying { fail(ProtocolError.invalidPayload); return }
            if let error { reading?.receive(.failure(error)) }
            else if let data = characteristic.value { reading?.receive(.success(data)) }
            else { reading?.receive(.failure(ProtocolError.invalidPayload)) }
            return
        }
        guard !closing, peripheral === self.peripheral, characteristic === notifier,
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
    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard !closing, peripheral === self.peripheral else { return }
        if invalidatedServices.contains(where: { $0.uuid == CBUUID(string: profile.service) }) {
            fail(ProtocolError.disconnected)
        }
    }

    func readQCY(_ key: QCYRead) async throws -> Data {
        guard let value = readEndpoints[key], !value.isNotifying, standardCharacteristic == nil,
              let peripheral else { throw ProtocolError.unsupported }
        try requireUniquePeer(peripheral)
        standardCharacteristic = value
        defer { if standardCharacteristic === value { standardCharacteristic = nil } }
        return try await readStandardValue()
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
    public func send(_ bytes: Data) async throws { try await submit(bytes) {} }

    func submit(_ bytes: Data, willWrite: () throws -> Void) async throws {
        if profile.standardRead {
            guard profile.service == LocalService.volume.uuid, bytes.count == 2,
                  bytes.first == 5 || bytes.first == 6 else { throw ProtocolError.unsupported }
        }
        guard let peripheral, let write=writeCharacteristic, !closing, peripheral.state == .connected else { throw ProtocolError.disconnected }
        let capacity=writeCapacity
        try await sendGate.acquire()
        defer { sendGate.release() }
        guard capacity === writeCapacity, !closing, peripheral.state == .connected else { throw ProtocolError.disconnected }
        let acknowledged = profile.standardRead || profile.service == BaseusProfile.service ||
            (qcyProfile == .crossky && write.properties.contains(.write))
        let type: CBCharacteristicWriteType = !acknowledged && write.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let mtu=peripheral.maximumWriteValueLength(for:type)
        guard mtu > 0 else { throw ProtocolError.disconnected }
        let fragments:[Data]
        if profile.singleFrame && bytes.count > mtu { throw ProtocolError.invalidPayload }
        if profile.bmapSegmentation { fragments=try BoseGATTCodec.encode(bytes,maximumWriteLength:mtu) }
        else { fragments=stride(from:0,to:bytes.count,by:mtu).map { bytes.subdata(in:$0..<min($0+mtu,bytes.count)) } }
        for (index, fragment) in fragments.enumerated() {
            func writeNow() throws {
                try Task.checkCancellation()
                guard !closing, capacity === writeCapacity, peripheral === self.peripheral,
                      peripheral.state == .connected else { throw ProtocolError.disconnected }
                do { try requireUniquePeer(peripheral) } catch { fail(error); throw error }
                if index == fragments.count - 1 { try willWrite() }
                peripheral.writeValue(fragment, for: write, type: type)
            }
            try Task.checkCancellation()
            guard !closing,capacity === writeCapacity,peripheral.state == .connected else { throw ProtocolError.disconnected }
            if type == .withoutResponse {
                try await capacity.send(canSend:{ peripheral.canSendWriteWithoutResponse }) {
                    try writeNow()
                }
            } else {
                let completion=TransportWrite()
                defer { if writing === completion { writing=nil } }
                try await completion.wait(abort:{ [weak self] error in
                    guard let self, self.writeCapacity === capacity else { return }
                    self.fail(error)
                },start:{
                    writing=completion
                    do { try writeNow() }
                    catch { completion.finish(.failure(error)) }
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
        settle?.cancel(); settle = nil; selectedPeripheral = nil; candidates.reset()
        standardCharacteristic = nil; notifier = nil; readEndpoints.removeAll()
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
