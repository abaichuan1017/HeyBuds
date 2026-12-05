import AppKit
import IOBluetooth
import HeyBudsBluetooth
import HeyBudsProtocol

/// System boundaries are injectable so lifecycle tests never discover or open radios.
@MainActor struct AppServices {
    var discover:(ModelCatalog) async -> Discovery.Result = { [inventory=SystemAudio.Inventory()] catalog in
        let paired=await Discovery.pairedDevices(catalog:catalog,includingSystemAudio:true)
        // Merge system audio outputs once, then split again: the manual override
        // list needs the rejected devices, and Inventory may add outputs that
        // IOBluetooth never reported for an admitted device.
        let enriched=await inventory.devices(paired:paired.admitted+paired.rejected)
        let rejected=Set(paired.rejected.map(\.id))
        return Discovery.Result(admitted:enriched.filter { !rejected.contains($0.id) },
                                rejected:enriched.filter { rejected.contains($0.id) })
    }
    var monitor:BluetoothConnectionMonitor? = BluetoothConnectionMonitor()
    var observeOutputs:((@escaping () -> Void) -> (() -> Void))? = SystemAudio.observeOutputs
    var volume=SystemAudio.VolumeService()
    var makeSession:(DeviceCandidate,EarbudFamily,String,String?,ModelCatalog) throws -> DeviceSession = { device,family,kind,override,catalog in
        let transport=try ControlTransportFactory.make(device:device,family:family,kind:kind)
        let local=IOBluetoothHostController.default()?.addressAsString().split(whereSeparator:{$0 == ":" || $0 == "-"}).compactMap { UInt8($0,radix:16) }
        return DeviceSession(transport:transport,name:device.protocolName,catalog:catalog,overrideID:override,family:family,localHostAddress:local,advertisedModelID:device.advertisedModelID)
    }
    var openAudio:(String) async -> Void = { address in
        _ = await Task.detached { IOBluetoothDevice(addressString:address)?.openConnection() }.value
    }
    var closeAudio:(String) async -> Void = { address in
        _ = await Task.detached { IOBluetoothDevice(addressString:address)?.closeConnection() }.value
    }
    var hasCompetitor:() -> Bool = {
        ["local.buds.menubar","com.aniketbudhwani.budsbar"].contains {
            !NSRunningApplication.runningApplications(withBundleIdentifier:$0).isEmpty
        }
    }
    var delay:(Duration) async throws -> Void = { try await Task.sleep(for:$0) }
}
