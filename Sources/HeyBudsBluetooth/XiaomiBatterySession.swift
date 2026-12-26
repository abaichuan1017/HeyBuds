// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor final class XiaomiBatterySession:AdditionalSession {
    private(set) var state=DeviceState()
    private(set) var model:DeviceModel?
    private(set) var ready=false
    var interactive=false
    var onChange:(() -> Void)?
    var onClose:((String?) -> Void)?
    private let profile:XiaomiProfile?
    private let baseModel:DeviceModel?
    private let source:(any SystemBatterySource)?
    private let operations=RequestGate()
    private var active=false,generation=UUID()
    private var poll:Task<Void,Never>?
    init(transport:EarbudTransport,name:String,catalog:ModelCatalog) {
        let selected=XiaomiProfile.named(name);profile=selected
        baseModel=selected.flatMap { catalog.model(id:$0.modelID) }
        model=baseModel.flatMap { selected?.presentationModel($0,aggregateBattery:true) }
        source=transport as? any SystemBatterySource
    }
    private func read() async throws {
        guard let source,let profile,let baseModel else { throw ProtocolError.unsupported }
        let token=generation,snapshot=try await source.snapshot()
        try Task.checkCancellation();guard active,generation == token else { throw ProtocolError.disconnected }
        var sample=DeviceState();sample.batteries=snapshot.batteries;sample.firmware=snapshot.firmware
        if !sample.batteries.isEmpty { sample.observedQueries.insert(Command.battery) }
        model=profile.presentationModel(baseModel,aggregateBattery:snapshot.aggregate)
        state=sample;onChange?()
    }
    func open() async throws {
        guard profile?.hasSystemBattery == true,let source,!active else { throw ProtocolError.unsupported }
        active=true
        do { try await source.open();try await read();ready=true;onChange?() }
        catch { close();throw error }
    }
    func initialize() async {
        guard ready else { return };let token=generation
        poll=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(self?.interactive == true ? 20 : 60)) } catch { return }
                guard let self,self.ready,self.generation == token else { return };await self.refresh()
            }
        }
    }
    func refresh() async {
        guard ready else { return };let token=generation
        do {
            try await operations.acquire();defer { operations.release() }
            guard active,generation == token else { return };try await read()
        } catch { if generation == token { close();onClose?(error.localizedDescription) } }
    }
    func canQuery(_ command:UInt16) -> Bool { command == Command.battery || command == Command.firmware }
    func canWrite(_ command:UInt16,reading:UInt16?=nil) -> Bool { false }
    func setNoise(_ mode:NoiseMode) async throws -> WriteOutcome { throw ProtocolError.unsupported }
    func close() { active=false;ready=false;generation=UUID();poll?.cancel();poll=nil;source?.close();state=DeviceState();onChange?() }
}
