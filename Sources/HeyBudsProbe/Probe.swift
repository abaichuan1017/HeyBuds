import Foundation
import AppKit
import HeyBudsProtocol
import HeyBudsBluetooth

@main struct HeyBudsProbe {
    @MainActor static func main() async {
        do {
            let args=CommandLine.arguments.dropFirst()
            let catalog=try ModelCatalog()
            if args.first == "catalog" {
                let rows=catalog.models.map { model -> [String:Any] in
                    var row:[String:Any]=[
                        "productID":model.id,"name":model.name,"brand":model.brand,"protocolFamily":model.family.rawValue,"aliases":model.aliases,
                        "sourceAdaptation":"imported","catalogValidation":"tested",
                        "protocolFixtureCoverage":["06C410","064014","066452","06EC10"].contains(model.id) ? "representative profile" : "catalog only",
                        "hardwareVerifiedFeatures":[String](),"noiseModes":model.noiseOptions.map { $0.mode.rawValue },
                        "eqWireIDs":model.presets.map { Int($0.id) },"spatialModes":model.spatialModes.map(Int.init),
                        "customEQBands":model.customEQFrequencies,"switches":model.features.map(\.key)
                    ]
                    if model.id == "xiaomi:buds4pro" {
                        row["protocolFixtureCoverage"]="simulated session"
                        row["contributorReport"]=["source":"https://github.com/abaichuan1017/HeyBuds/pull/5",
                                                  "firmware":"2.5.7.4","macOS":"27.0","variant":"unknown"]
                    }
                    return row
                }
                let data=try JSONSerialization.data(withJSONObject:rows,options:[.prettyPrinted,.sortedKeys])
                FileHandle.standardOutput.write(data); print("")
            } else if args.first == "devices" {
                for (i,device) in await Discovery.paired(catalog:catalog).enumerated() { print("\(i+1). \(device.name) · audio=\(device.audioConnected)") }
            } else if args.first == "read" {
                guard let lease = SessionLease(.controller) else {
                    throw TransportFailure.unavailable("Another controller is active. Finish setup or quit HeyBuds first.")
                }
                defer { withExtendedLifetime(lease) {} }
                let devices=await Discovery.paired(catalog:catalog)
                guard let device=devices.first(where:{$0.audioConnected}) else { throw TransportFailure.unavailable("No paired connected earbuds. Use HeyBuds.app to grant Bluetooth permission.") }
                guard let family=device.family ?? catalog.family(name:device.protocolName) else { throw ProtocolError.unsupported }
                let kind=family == .xiaomi && XiaomiProfile.named(device.protocolName)?.systemBatteryOnly == true ? "System" : args.contains("--ble") || family.transportKinds(for:device.protocolName) == ["BLE"] ? "BLE" : "RFCOMM"
                let transport=try ControlTransportFactory.make(device:device,family:family,kind:kind)
                let session=DeviceSession(transport:transport,name:device.protocolName,catalog:catalog,family:family,advertisedModelID:device.advertisedModelID)
                defer { session.close() }
                try await session.open(); await session.initialize()
                let s=session.state
                let report:[String:Any]=["productID":s.productID ?? "unknown","model":session.model?.name ?? "unknown",
                    "transport":transport.label,"battery":Dictionary(uniqueKeysWithValues:s.batteries.map { (String($0.key.rawValue),$0.value.percent) }),
                    "noise":s.noise?.rawValue ?? "unknown","eq":s.eq.map(Int.init) ?? -1,"spatial":s.spatial.map(Int.init) ?? -1,
                    "queries":s.observedQueries.sorted().map { String(format:"%04X",$0) }]
                let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
                FileHandle.standardOutput.write(data); print("")
            } else {
                print("heybuds-probe catalog | devices | read [--ble]\nRead-only hardware inspection: quit HeyBuds and other controllers first. The terminal requires Bluetooth permission.")
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1)
        }
    }
}
