// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from HeySpeaker 682569d. Protocol observations:
// https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/PROTOCOL.md
import CoreBluetooth
import Combine
import Foundation

@MainActor
final class LuminaModel: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    enum Phase { case idle, scanning, selection, connecting, ready, busy }
    struct Candidate: Identifiable {
        let peripheral: CBPeripheral
        let name: String
        let signal: Int
        var id: UUID { peripheral.identifier }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message = ""
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var status: LuminaSnapshot?
    private var central: CBCentralManager?
    private var target: CBPeripheral?
    private var fields: [LuminaField: CBCharacteristic] = [:]
    private var beforeTrial: LuminaExchange?
    private var exchange = LuminaExchange()
    private var timer: Task<Void, Never>?

    func close() {
        timer?.cancel()
        timer = nil
        central?.delegate = nil
        target?.delegate = nil
        if central?.isScanning == true { central?.stopScan() }
        if let target, central?.state == .poweredOn { central?.cancelPeripheralConnection(target) }
        central = nil
        target = nil
        candidates = []
        fields = [:]
        beforeTrial = nil
        exchange = LuminaExchange()
        status = nil
        phase = .idle
        message = ""
    }

    private func end(_ reason: String) {
        close()
        message = reason
    }

    private func rejected() {
        end(L("仅支持型号 1073451、固件 1.0.1 的完整控制服务。", "Requires model 1073451, firmware 1.0.1 and compatible controls."))
    }

    private func failed() {
        end(L("蓝牙操作未确认。请关闭其他控制应用并重试。", "Operation unconfirmed. Close other speaker apps and retry."))
    }

    private func after(_ milliseconds: Int, _ action: @escaping @MainActor (LuminaModel) -> Void) {
        timer?.cancel()
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    func scan() {
        guard phase == .idle else { return }
        phase = .scanning
        message = ""
        after(20000) { $0.failed() }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central else { return }
        switch manager.state {
        case .poweredOn:
            guard phase == .scanning, !manager.isScanning else { return }
            manager.scanForPeripherals(withServices: [CBUUID(string: "FFC0")])
            after(9000) { owner in
                owner.central?.stopScan()
                if owner.candidates.isEmpty {
                    owner.end(L("未找到 Lumina。请关闭手机控制应用再试。", "No Lumina found. Close the phone app and retry."))
                } else {
                    owner.phase = .selection
                }
            }
        case .unknown where phase == .scanning: break
        case .unauthorized:
            end(L("请在系统设置中允许蓝牙访问。", "Allow Bluetooth in System Settings."))
        default:
            end(L("蓝牙不可用，请开启蓝牙后重试。", "Bluetooth unavailable. Turn it on and retry."))
        }
    }

    func centralManager(_ manager: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard manager === central, phase == .scanning,
              let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
              name.localizedCaseInsensitiveContains("Lumina"),
              !candidates.contains(where: { $0.id == peripheral.identifier }) else { return }
        candidates.append(Candidate(peripheral: peripheral, name: name, signal: RSSI.intValue))
    }

    func selectable(_ item: Candidate) -> Bool {
        phase == .selection && central?.isScanning == false &&
            candidates.contains { $0.peripheral === item.peripheral } &&
            SpeakerCheck.uniqueName(item.name, among: candidates.map(\.name))
    }

    func connect(_ item: Candidate) -> Bool {
        guard selectable(item), let central else { return false }
        phase = .connecting
        target = item.peripheral
        candidates = []
        after(15000) { $0.failed() }
        central.connect(item.peripheral)
        return true
    }

    func centralManager(_ manager: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard manager === central, peripheral === target, phase == .connecting else { return }
        peripheral.delegate = self
        peripheral.discoverServices(Array(Set(LuminaField.allCases.map(\.service))))
    }

    func centralManager(_ manager: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard manager === central, peripheral === target else { return }
        failed()
    }

    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard manager === central, peripheral === target else { return }
        end(L("控制已断开，未完成的设置请以音箱为准。", "Controls disconnected. Check the speaker for pending changes."))
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === target else { return }
        failed()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === target, phase == .connecting else { return }
        guard error == nil, let services = peripheral.services else { return failed() }
        for (id, keys) in Dictionary(grouping: LuminaField.allCases, by: \.service) {
            let group = services.filter { $0.uuid == id }
            guard group.count == 1 else { return rejected() }
            peripheral.discoverCharacteristics(keys.map(\.uuid), for: group[0])
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === target, phase == .connecting else { return }
        guard error == nil, let chars = service.characteristics else { return failed() }
        for key in LuminaField.allCases where key.service == service.uuid {
            let matches = chars.filter { $0.uuid == key.uuid }
            guard matches.count == 1, key.accepts(matches[0].properties), fields[key] == nil else { return rejected() }
            fields[key] = matches[0]
        }
        if fields.count == LuminaField.allCases.count { performNext() }
    }

    func send(_ action: LuminaAction? = nil, restoring: Bool = false) {
        let original = exchange
        guard phase == .ready, exchange.start(action) else { return }
        beforeTrial = action != nil && !restoring ? original : nil
        phase = .busy
        message = ""
        performNext()
    }

    private func performNext() {
        timer?.cancel()
        guard let target, target.state == .connected else { return failed() }
        guard let step = exchange.next else {
            guard let snapshot = exchange.snapshot else { return rejected() }
            beforeTrial = nil
            status = snapshot
            phase = .ready
            if let match = exchange.matches {
                message = match
                    ? L("回读一致，实际效果请以音箱为准。", "Readback matches. Check the speaker for the result.")
                    : L("回读不一致，稍后刷新或查看音箱。", "Readback differs. Refresh later or check the speaker.")
            }
            return
        }
        after(6000) { owner in
            // Discard incomplete trial reads. Preserve the original snapshot
            // only to attempt restoration, never to confirm the trial.
            if let baseline = owner.beforeTrial, owner.target?.state == .connected,
               case .read = owner.exchange.next {
                owner.beforeTrial = nil
                owner.exchange = baseline
                owner.phase = .ready
            } else { owner.failed() }
        }
        switch step {
        case .settle:
            after(900) { owner in
                guard owner.exchange.advance(.settle) else { return owner.failed() }
                owner.performNext()
            }
        case .read(let key):
            guard let field = fields[key] else { return failed() }
            target.readValue(for: field)
        case let .write(key, data):
            guard LuminaField.controls.contains(key), let field = fields[key] else { return failed() }
            target.writeValue(data, for: field, type: .withResponse)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor field: CBCharacteristic, error: Error?) {
        guard peripheral === target, case let .read(key) = exchange.next, field === fields[key] else { return }
        guard error == nil, exchange.advance(.read(key), data: field.value) else { return failed() }
        performNext()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor field: CBCharacteristic, error: Error?) {
        guard peripheral === target, case let .write(key, bytes) = exchange.next, field === fields[key] else { return }
        guard error == nil, exchange.advance(.write(key, bytes)) else { return failed() }
        performNext()
    }
}
