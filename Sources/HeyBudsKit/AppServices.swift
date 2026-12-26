import AppKit
import IOBluetooth
import HeyBudsBluetooth
import HeyBudsProtocol

/// System boundaries are injectable so lifecycle tests never discover or open radios.
@MainActor package struct AppServices {
    package init() {}
    package var discover:(ModelCatalog) async -> [DeviceCandidate] = { [inventory=SystemAudio.Inventory()] catalog in
        let paired=await Discovery.pairedDevices(catalog:catalog)
        return await inventory.devices(paired:paired)
    }
    package var monitor:BluetoothConnectionMonitor? = BluetoothConnectionMonitor()
    package var observeOutputs:((@escaping () -> Void) -> (() -> Void))? = SystemAudio.observeOutputs
    package var volume=SystemAudio.VolumeService()
    var observeListening: HealthCenter.Observe = { route, update in
        let listener = SystemAudio.ListeningObserver(route: route, update: update)
        return { listener.stop() }
    }
    package var refreshServices: (String) async -> Bool = { await Discovery.refreshServices(address: $0) }
    package var attachedServices: (String) async -> AttachedBLE? = { await AttachedBLE.connected(name: $0) }
    package var makeLocalSession: (DeviceCandidate, LocalService, LocalProfile?, ModelCatalog) throws -> DeviceSession = {
        device, service, profile, catalog in
        guard device.audioConnected, device.automaticallyVisible, device.localServices.contains(service),
              let address = device.classicAddress else { throw ProtocolError.unsupported }
        if service.isBLE {
            guard let peer = device.blePeer, let settings = BLEControlProfile.local(service) else { throw ProtocolError.unsupported }
            let transport = BLETransport(name: device.name, profile: settings, pinnedPeer: peer)
            return try DeviceSession(transport: transport, catalog: catalog, service: service, saved: profile, peer: peer)
        }
        return try DeviceSession(transport: RFCOMMTransport(address: address, serviceUUID: service.uuid),
                                 catalog: catalog, service: service, saved: profile)
    }
    package var makeSession:(DeviceCandidate,EarbudFamily,String,String?,ModelCatalog) throws -> DeviceSession = { device,family,kind,override,catalog in
        let transport=try ControlTransportFactory.make(device:device,family:family,kind:kind,px8RouteIsCurrent:{
            SystemAudio.matchesPx8S2(device)
        })
        let local=IOBluetoothHostController.default()?.addressAsString().split(whereSeparator:{$0 == ":" || $0 == "-"}).compactMap { UInt8($0,radix:16) }
        return DeviceSession(transport:transport,name:device.protocolName,catalog:catalog,overrideID:override,family:family,localHostAddress:local,advertisedModelID:device.advertisedModelID)
    }
    package var openAudio:(String) async -> Void = { address in
        _ = await Task.detached { IOBluetoothDevice(addressString:address)?.openConnection() }.value
    }
    package var closeAudio:(String) async -> Void = { address in
        _ = await Task.detached { IOBluetoothDevice(addressString:address)?.closeConnection() }.value
    }
    package var hasLegacyController: () -> Bool = {
        !NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.legacyBundleID).isEmpty ||
        NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID).contains {
            SessionLease.status(.application) != .held($0.processIdentifier)
        }
    }
    package var hasCompetitor:() -> Bool = {
        ["local.buds.menubar","com.aniketbudhwani.budsbar"].contains {
            !NSRunningApplication.runningApplications(withBundleIdentifier:$0).isEmpty
        }
    }
    package var delay:(Duration) async throws -> Void = { try await Task.sleep(for:$0) }
}
