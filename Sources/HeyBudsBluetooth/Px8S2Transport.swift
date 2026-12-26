import CoreBluetooth
import Foundation
import HeyBudsProtocol

/// Discovery cannot use a fixed service UUID. Wait for the whole scan window
/// and for every service's filtered characteristic discovery before choosing.
struct Px8S2Discovery {
    private var candidates = Set<UUID>()
    mutating func observe(id: UUID, advertisedName: String?) {
        guard let advertisedName, Px8S2Protocol.matches(advertisedName) else { return }
        candidates.insert(id)
    }
    var ambiguous: Bool { candidates.count > 1 }
    var soleCandidate: UUID? { candidates.count == 1 ? candidates.first : nil }

    static func isUniquePair(requests: [ObjectIdentifier], responses: [ObjectIdentifier]) -> Bool {
        requests.count == 1 && responses.count == 1 && requests.first == responses.first
    }
}

@MainActor final class Px8S2Transport: NSObject, BLESubmitting,
    @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    var onEvent: ((TransportEvent) -> Void)?
    let label = "Px8 S2 BLE RPC"
    private let requestID = CBUUID(string:Px8S2Protocol.requestUUID)
    private let responseID = CBUUID(string:Px8S2Protocol.responseUUID)
    private let validRoute: () -> Bool
    private var manager: CBCentralManager?
    private var peer: CBPeripheral?
    private var discovery = Px8S2Discovery()
    private var scan: Task<Void,Never>?
    private var outstanding = Set<ObjectIdentifier>()
    private var requests: [CBCharacteristic] = []
    private var responses: [CBCharacteristic] = []
    private var opening: TransportWrite?
    private var writing: TransportWrite?
    private var capacity = BLEWriteCapacity()

    init(validRoute: @escaping () -> Bool) { self.validRoute = validRoute }

    func open() async throws {
        guard manager == nil, validRoute() else { throw ProtocolError.unsupported }
        let pending = TransportWrite()
        opening = pending
        do {
            try await pending.wait(timeout:14, abort:{ [weak self] error in self?.fail(error) }) {
                manager = CBCentralManager(delegate:self, queue:.main)
            }
        } catch {
            // A previous open may resume after another attempt started.
            if opening === pending { close() }
            throw error
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager, central.state != .unknown else { return }
        guard central.state == .poweredOn else { fail(); return }
        guard scan == nil, opening != nil, peer == nil else { return }
        central.scanForPeripherals(withServices:nil, options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
        scan = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            guard let self, central === self.manager else { return }
            central.stopScan()
            guard !self.discovery.ambiguous else { self.fail(TransportFailure.ambiguousPeer); return }
            guard self.validRoute(), let peer = self.peer,
                  self.discovery.soleCandidate == peer.identifier else { self.fail(); return }
            self.scan = nil
            central.connect(peer)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard central === manager, scan != nil else { return }
        // A cached CoreBluetooth name must not promote a generic LE_BWHP advertisement.
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        discovery.observe(id:peripheral.identifier, advertisedName:name)
        if discovery.soleCandidate == peripheral.identifier { peer = peripheral }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, peripheral === peer, opening != nil else { return }
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if central === manager, peripheral === peer { fail() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if central === manager, peripheral === peer { fail() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === peer, opening != nil else { return }
        guard error == nil, let services = peripheral.services, !services.isEmpty else { fail(); return }
        outstanding = Set(services.map(ObjectIdentifier.init))
        for service in services { peripheral.discoverCharacteristics([requestID,responseID], for:service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === peer, opening != nil, outstanding.remove(ObjectIdentifier(service)) != nil else { return }
        guard error == nil else { fail(); return }
        for c in service.characteristics ?? [] {
            if c.uuid == requestID { requests.append(c) }
            if c.uuid == responseID { responses.append(c) }
        }
        guard outstanding.isEmpty else { return }
        let tx = requests.compactMap { $0.service.map(ObjectIdentifier.init) }
        let rx = responses.compactMap { $0.service.map(ObjectIdentifier.init) }
        guard requests.count == 1, responses.count == 1, Px8S2Discovery.isUniquePair(requests:tx,responses:rx),
              let request = requests.first, let response = responses.first,
              !request.properties.intersection([.write,.writeWithoutResponse]).isEmpty,
              !response.properties.intersection([.notify,.indicate]).isEmpty, validRoute() else { fail(); return }
        peripheral.setNotifyValue(true, for:response)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === responses.first else { return }
        guard error == nil, characteristic.isNotifying, validRoute() else { fail(); return }
        opening?.finish(.success(())); opening = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === responses.first, opening == nil else { return }
        guard error == nil, let value = characteristic.value else { fail(); return }
        onEvent?(.data(value))
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        if peripheral === peer { fail() }
    }

    func send(_ bytes: Data) async throws { try await submit(bytes) {} }

    func submit(_ bytes: Data, willWrite: () throws -> Void) async throws {
        try Task.checkCancellation()
        guard Px8S2Protocol.permittedRequest(bytes), opening == nil, writing == nil,
              let device = peer, device.state == .connected,
              let request = requests.first, responses.first?.isNotifying == true,
              validRoute() else { throw ProtocolError.unsupported }
        let type: CBCharacteristicWriteType = request.properties.contains(.write) ? .withResponse : .withoutResponse
        guard bytes.count <= device.maximumWriteValueLength(for:type) else { throw ProtocolError.invalidPayload }
        if type == .withoutResponse {
            try await capacity.send(canSend:{ device.canSendWriteWithoutResponse }) {
                guard peer === device, validRoute(), device.state == .connected else { throw ProtocolError.disconnected }
                try willWrite()
                device.writeValue(bytes, for:request, type:type)
            }
        } else {
            let completion = TransportWrite()
            writing = completion
            defer { if writing === completion { writing = nil } }
            try await completion.wait(abort:{ [weak self] error in self?.fail(error) }) {
                guard !Task.isCancelled, peer === device, validRoute(), device.state == .connected else {
                    completion.finish(.failure(ProtocolError.disconnected)); return
                }
                do { try willWrite() }
                catch { completion.finish(.failure(error)); return }
                device.writeValue(bytes, for:request, type:type)
            }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral === peer { capacity.signal() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === requests.first else { return }
        if error != nil { fail() } else { writing?.finish(.success(())) }
    }

    private func fail(_ error: Error = ProtocolError.disconnected) {
        let wasReady = manager != nil && opening == nil
        opening?.finish(.failure(error)); writing?.finish(.failure(error))
        close()
        if wasReady { onEvent?(.closed(nil)) }
    }

    func close() {
        scan?.cancel(); scan = nil
        manager?.stopScan()
        if let peer { peer.delegate = nil; manager?.cancelPeripheralConnection(peer) }
        manager?.delegate = nil; manager = nil; peer = nil
        opening?.finish(.failure(ProtocolError.disconnected)); opening = nil
        writing?.finish(.failure(ProtocolError.disconnected)); writing = nil
        capacity.close(); capacity = BLEWriteCapacity()
        outstanding.removeAll(); requests.removeAll(); responses.removeAll()
        discovery = Px8S2Discovery()
    }
}
