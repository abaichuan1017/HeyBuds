// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from HeySpeaker 682569d. Protocol observations:
// https://github.com/kralonur/edifier-speakers-ble/tree/985ca8f50a4898af32a2769cb4b0fb1bd8962aa5/docs
import CoreBluetooth
import SwiftUI

@MainActor
final class EdifierModel: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    struct Candidate: Identifiable {
        let device: CBPeripheral
        let name: String
        let signal: Int
        var id: UUID { device.identifier }
    }

    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var session: EdifierSession?
    @Published private(set) var active = false
    @Published private(set) var scanComplete = false
    @Published private(set) var status = ""

    private var manager: CBCentralManager?
    private var device: CBPeripheral?
    // A timed-out trial can still have changed the speaker. Retain the
    // validated baseline for a single restoration on the same live link.
    private var beforeTrial: EdifierSession?
    private var receive: CBCharacteristic?
    private var transmit: CBCharacteristic?
    private var timer: Task<Void, Never>?
    private static let services = EdifierProfile.allCases.map { CBUUID(string: $0.service) }
    private static let rx = CBUUID(string: EdifierProfile.receive)
    private static let tx = CBUUID(string: EdifierProfile.transmit)

    func scan() {
        guard !active else { return }
        status = L("正在打开蓝牙…", "Starting Bluetooth…")
        active = true
        manager = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
        timeout()
    }

    private func schedule(_ seconds: Double, _ action: @escaping @MainActor (EdifierModel) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            if let self, !Task.isCancelled { action(self) }
        }
    }

    private func timeout(_ seconds: Double = 5) {
        schedule(seconds) { model in
            if let baseline = model.beforeTrial, model.device?.state == .connected {
                model.beforeTrial = nil
                model.session = baseline
            } else if model.session?.target != nil {
                model.fail(L("未能核实更改，请重新连接。", "Change unconfirmed. Reconnect to check."))
            } else if model.session?.waitingFor == .backlight {
                model.session?.omitUnavailableLight()
                model.status = L("未读到智能背光设置。", "Backlight settings unavailable.")
            } else {
                model.fail(L("未能验证音箱，请重试。", "Could not verify speaker. Try again."))
            }
        }
    }

    func close() {
        timer?.cancel()
        timer = nil
        manager?.delegate = nil
        if manager?.isScanning == true { manager?.stopScan() }
        device?.delegate = nil
        if let device, manager?.state == .poweredOn { manager?.cancelPeripheralConnection(device) }
        manager = nil
        device = nil
        receive = nil
        transmit = nil
        beforeTrial = nil
        session = nil
        candidates = []
        active = false
        scanComplete = false
        status = ""
    }

    private func fail(_ message: String) {
        close()
        status = message
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .poweredOn:
            guard device == nil, !central.isScanning else { return }
            status = L("正在查找附近的音箱…", "Looking for speakers nearby…")
            // Some units advertise a generic name, others only a search UUID.
            central.scanForPeripherals(withServices: nil)
            schedule(10) { model in
                model.manager?.stopScan()
                if model.candidates.isEmpty {
                    model.fail(L("未找到音箱。可在播放蓝牙音频时重试。", "No speakers found. Retry during Bluetooth playback."))
                } else {
                    model.scanComplete = true
                    model.status = L("请选择要控制的音箱。", "Choose a speaker to control.")
                }
            }
        case .unknown: break
        case .unauthorized:
            fail(L("请在系统设置中允许蓝牙访问。", "Allow Bluetooth in System Settings."))
        default:
            fail(L("蓝牙不可用，请检查系统设置。", "Bluetooth unavailable. Check System Settings."))
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData info: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, central.isScanning, device == nil,
              info[CBAdvertisementDataIsConnectable] as? Bool != false,
              !candidates.contains(where: { $0.id == peripheral.identifier }) else { return }
        let name = info[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = info[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let search = Self.services + [CBUUID(string: "F600"), CBUUID(string: "4503")]
        guard name.uppercased().hasPrefix("EDIFIER ") ||
                services.contains(where: search.contains) else { return }
        let label = name.isEmpty ? "EDIFIER" : name
        candidates.append(Candidate(device: peripheral, name: label, signal: RSSI.intValue))
    }

    func selectable(_ item: Candidate) -> Bool {
        scanComplete && manager?.isScanning == false && device == nil &&
            candidates.contains { $0.device === item.device } &&
            SpeakerCheck.uniqueName(item.name, among: candidates.map(\.name))
    }

    func connect(_ item: Candidate) -> Bool {
        guard selectable(item), let manager else { return false }
        scanComplete = false
        candidates = []
        status = L("正在验证音箱型号…", "Verifying speaker model…")
        device = item.device
        item.device.delegate = self
        manager.connect(item.device)
        timeout(35)
        return true
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, peripheral === device else { return }
        peripheral.discoverServices(Self.services)
        timeout(10)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === manager, peripheral === device else { return }
        fail(L("无法连接，请关闭其他控制软件再试。", "Cannot connect. Close other controls and retry."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === manager, peripheral === device else { return }
        fail(session?.target == nil
             ? L("音箱控制已断开。", "Speaker control disconnected.")
             : L("连接已断开，更改未确认。", "Disconnected. Change unconfirmed."))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device else { return }
        let services = peripheral.services ?? []
        guard error == nil,
              let profile = EdifierProfile.identify(services: services.map({ $0.uuid.uuidString })),
              let service = services.first(where: { $0.uuid == CBUUID(string: profile.service) }) else {
            return fail(L("没有找到 M60 或 M90 控制服务。", "M60 or M90 control service unavailable."))
        }
        session = EdifierSession(profile: profile)
        peripheral.discoverCharacteristics([Self.rx, Self.tx], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device else { return }
        let chars = service.characteristics ?? []
        guard error == nil, service.uuid.uuidString == session?.profile.service,
              chars.filter({ $0.uuid == Self.rx }).count == 1,
              chars.filter({ $0.uuid == Self.tx }).count == 1,
              let rx = chars.first(where: { $0.uuid == Self.rx }),
              let tx = chars.first(where: { $0.uuid == Self.tx }),
              !rx.properties.intersection([.notify, .indicate]).isEmpty,
              !tx.properties.intersection([.write, .writeWithoutResponse]).isEmpty else {
            return fail(L("音箱控制通道不匹配。", "Unexpected speaker control channel."))
        }
        receive = rx
        transmit = tx
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === device else { return }
        if invalidatedServices.contains(where: { Self.services.contains($0.uuid) }) {
            fail(L("控制服务已更改，请重新连接。", "Service changed. Reconnect to verify."))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic === receive else { return }
        guard error == nil, characteristic.isNotifying else {
            return fail(L("无法读取音箱状态。", "Cannot read speaker state."))
        }
        refresh()
    }

    private func send(_ data: Data) -> Bool {
        guard let device, device.state == .connected, let transmit, receive?.isNotifying == true else { return false }
        let type: CBCharacteristicWriteType = transmit.properties.contains(.write) ? .withResponse : .withoutResponse
        guard type == .withResponse || device.canSendWriteWithoutResponse else { return false }
        device.writeValue(data, for: transmit, type: type)
        return true
    }

    func refresh() {
        guard session?.busy == false else { return }
        status = L("正在读取音箱…", "Reading speaker…")
        query(.input)
    }

    private func query(_ key: EdifierSetting.Query) {
        guard let data = session?.read(key), send(data) else { return communicationError() }
        timeout()
    }

    func change(_ value: EdifierSetting, restoring: Bool = false) {
        let original = session
        guard let request = session?.change(value, restoring: restoring) else { return }
        beforeTrial = restoring ? nil : original
        guard send(request) else { return communicationError() }
        status = L("正在等待音箱回读…", "Waiting for speaker readback…")
        schedule(value.query == .input ? 3.1 : 0.6) { model in
            model.query(value.query)
        }
    }

    private func communicationError() {
        fail(L("通信失败，状态未确认。请重新连接。", "Communication failed. Reconnect to check."))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic === transmit else { return }
        if error != nil { communicationError() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic === receive else { return }
        guard error == nil, let data = characteristic.value else { return communicationError() }
        let queryReceived = session?.waitingFor
        guard let result = session?.receive(data) else { return }
        timer?.cancel()
        beforeTrial = nil
        switch result {
        case .read:
            if queryReceived == .input, session?.profile == .m60 {
                query(.backlight)
            } else {
                status = ""
            }
        case .confirmed: status = L("已通过音箱回读确认。", "Confirmed by speaker readback.")
        case .mismatch: status = L("回读不符，已显示音箱返回的设置。", "Mismatch. Showing the speaker’s reported setting.")
        }
    }
}
