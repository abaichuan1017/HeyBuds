import Foundation
import IOBluetooth
import HeyBudsProtocol

public enum TransportEvent { case data(Data), closed(String?) }
public enum TransportFailure: Error, LocalizedError {
    case unavailable(String)
    public var errorDescription: String? { if case .unavailable(let reason)=self { return reason }; return nil }
}
@MainActor public protocol EarbudTransport: AnyObject {
    var onEvent: ((TransportEvent) -> Void)? { get set }
    var label: String { get }
    /// The Bluetooth service selected for this connection, when known.
    var serviceUUID: String? { get }
    func open() async throws
    func send(_ bytes: Data) async throws
    func close()
}
public extension EarbudTransport {
    var serviceUUID: String? { nil }
}
public struct BluetoothAudioRoute: Equatable, Hashable, Sendable {
    public let uid:String
    public let objectID:UInt32
    public init(uid:String, objectID:UInt32) { self.uid=uid; self.objectID=objectID }
}
struct BluetoothProductID: Hashable {
    let source: UInt16
    let vendor: UInt16
    let product: UInt16

    var family: EarbudFamily? {
        switch (source, vendor) {
        case (1, 0x009E): return .bose  // Bluetooth SIG
        case (2, 0x054C): return .sony  // USB-IF
        default: return nil
        }
    }
    var modelID: String? {
        switch family {
        case .sony: return SonyProfile.product(product)?.modelID
        case .bose: return BoseProfile.allCases.first { $0.productID == product }?.modelID
        default: return nil
        }
    }
    static func primaryRecords(in records: [IOBluetoothSDPServiceRecord]) -> Set<Self> {
        Set(records.compactMap { record in
            guard let classes = record.getAttributeDataElement(1)?.getArrayValue() as? [IOBluetoothSDPDataElement],
                  classes.contains(where:{ $0.getUUIDValue()?.isEqual(IOBluetoothSDPUUID(uuid16:0x1200)) == true }),
                  let primary = record.getAttributeDataElement(0x0204), primary.getTypeDescriptor() == 5,
                  primary.getNumberValue()?.boolValue == true else { return nil }
            func uint16(_ attribute: UInt16) -> UInt16? {
                guard let value = record.getAttributeDataElement(attribute),
                      value.getTypeDescriptor() == 1, value.getSize() == 2 else { return nil }
                return value.getNumberValue()?.uint16Value
            }
            guard let source = uint16(0x0205), let vendor = uint16(0x0201), let product = uint16(0x0202) else { return nil }
            return Self(source:source, vendor:vendor, product:product)
        })
    }
}
public struct DeviceCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public package(set) var audioConnected: Bool
    public let classicAddress: String?
    public let family: EarbudFamily?
    public let controlServiceUUID:String?
    public let protocolName:String
    public let advertisedModelID:String?
    let hasFastPairService:Bool
    public var systemAudioOnly:Bool
    public var audioRoute:BluetoothAudioRoute?
    public init(id: String, name: String, audioConnected: Bool, classicAddress: String?, family:EarbudFamily?=nil,controlServiceUUID:String?=nil,
                protocolName:String?=nil, advertisedModelID:String?=nil, systemAudioOnly:Bool=false, audioRoute:BluetoothAudioRoute?=nil, hasFastPairService:Bool=false) {
        self.id=id; self.name=name; self.audioConnected=audioConnected; self.classicAddress=classicAddress;self.family=family;self.controlServiceUUID=controlServiceUUID
        self.protocolName=protocolName ?? name; self.advertisedModelID=advertisedModelID; self.systemAudioOnly=systemAudioOnly; self.audioRoute=audioRoute
        self.hasFastPairService=hasFastPairService
    }
    public func model(in catalog:ModelCatalog, override:String?=nil) -> DeviceModel? {
        guard !systemAudioOnly else { return nil }
        if let advertisedModelID { return catalog.model(id:advertisedModelID) }
        if (family == .nothing && hasFastPairService) || (family == .sennheiser && controlServiceUUID == SennheiserProfile.service) { return nil }
        if family == .samsung {
            return SamsungProfile.named(protocolName,on:controlServiceUUID).flatMap { catalog.model(id:$0.modelID) }
        }
        return catalog.model(productID:nil,name:protocolName,override:override,matching:family)
    }
}
@MainActor public enum Discovery {
    public static let service = "0000079A-D102-11E1-9B23-00025B00A5A5"
    public static let write = "0100079A-D102-11E1-9B23-00025B00A5A5"
    public static let notify = "0200079A-D102-11E1-9B23-00025B00A5A5"
    public nonisolated static func uuid(_ string:String="0000079A-D102-11E1-9B23-00025B00A5A5") -> IOBluetoothSDPUUID {
        var value=UUID(uuidString:string)!.uuid
        let bytes=withUnsafeBytes(of:&value) { Array($0) }
        return IOBluetoothSDPUUID(bytes:bytes,length:16)
    }
    /// A2DP Sink and Hands-Free: the two profiles an earbud exposes as the audio
    /// receiver. Phones expose the source/AG side instead, which is not evidence.
    public nonisolated static let audioSinkServices=["0000110B-0000-1000-8000-00805F9B34FB",
                                         "0000111E-0000-1000-8000-00805F9B34FB"]
    /// Three-state identity decision for a paired device.
    /// A known Audio/Video class is enough; a class that names a computer, phone
    /// or peripheral never is. The cached class is often 0 for Bluetooth LE
    /// peripherals, so an unknown class falls back to the audio sink records:
    /// a mouse, keyboard or iPad has none, an earbud normally does. The result is
    /// only a first pass — the app can add back or hide any device by hand.
    public nonisolated static func admits(classOfDevice:UInt32,hasAudioSink:Bool) -> Bool {
        switch (classOfDevice >> 8) & 0x1F {
        case 0x04: return true
        case 0x00, 0x1F: return hasAudioSink
        default: return false
        }
    }
    public struct Result: Sendable, Equatable {
        public let admitted:[DeviceCandidate]
        /// Devices that failed the identity check. They are the candidates a
        /// manual override can add back, so a misjudged earbud is never lost.
        public let rejected:[DeviceCandidate]
        public init(admitted:[DeviceCandidate]=[],rejected:[DeviceCandidate]=[]) {
            self.admitted=admitted; self.rejected=rejected
        }
    }
    nonisolated static func candidate(name:String,address:String,connected:Bool,catalog:ModelCatalog,
                                      advertised:[EarbudFamily:[String]],samsungID:SamsungProfile.AdvertisedIdentity,
                                      isAudio:Bool,includingSystemAudio:Bool,productIDs:Set<BluetoothProductID> = [],hasFastPairService:Bool=false) -> DeviceCandidate? {
        let services=Set(advertised.keys)
        let hardwareSamsung = services.contains(.samsung) && samsungID != .absent
        let product=productIDs.first
        let hardwareFamily=product?.family
        var hardwareModelID=product?.modelID
        if hardwareSamsung, case .model(let profile)=samsungID { hardwareModelID=profile.modelID }
        let family=hardwareFamily ?? (hardwareSamsung ? .samsung : catalog.routingFamily(name:name,services:services))
        let protocolName=hardwareModelID.flatMap { catalog.model(id:$0)?.name } ?? (hardwareFamily == .sony ? "" : name)
        let available=family.flatMap { advertised[$0] } ?? []
        let service=family?.serviceUUID(for:protocolName,among:available)
        var systemOnly = family == nil
        if productIDs.count > 1 || (hardwareFamily != nil && (hardwareSamsung || (!services.isEmpty && available.isEmpty))) {
            systemOnly = true
        } else if hardwareFamily == .bose {
            systemOnly = hardwareModelID == nil
        } else if hardwareFamily == .sony {
            if let known = product.flatMap({ SonyProfile.product($0.product) }) {
                systemOnly = !available.isEmpty && service != known.serviceUUID
            } else { systemOnly = service == nil }
        } else if family == .samsung {
            systemOnly = samsungID == .unknown || SamsungProfile.named(protocolName,on:service) == nil
        } else if family == .nothing, service == NothingProfile.service, hasFastPairService {
            systemOnly = false
        } else if let family, [.google,.bose,.nothing,.jbl,.soundcore].contains(family) {
            systemOnly = catalog.model(productID:nil,name:protocolName,matching:family) == nil
        } else if available.isEmpty, isAudio, catalog.model(productID:nil,name:protocolName,matching:family) == nil {
            systemOnly = true
        }
        guard !systemOnly || (includingSystemAudio && (isAudio || !services.isEmpty)) else { return nil }
        guard hardwareFamily == nil || isAudio || !services.isEmpty else { return nil }
        return DeviceCandidate(id:address,name:name,audioConnected:connected,classicAddress:address,
                               family:systemOnly ? nil : family,controlServiceUUID:systemOnly ? nil : service,
                               protocolName:systemOnly ? name : protocolName,advertisedModelID:systemOnly ? nil : hardwareModelID,
                               systemAudioOnly:systemOnly,hasFastPairService:hasFastPairService)
    }
    /// Paired devices split by the identity check. System-audio-only devices are
    /// classified the same way, so a paired laptop or phone does not raise tips.
    public static func pairedDevices(catalog:ModelCatalog?=nil,includingSystemAudio:Bool=false) async -> Result {
        // IOBluetooth may wait for its CoreBluetooth coordinator to initialize.
        // Keep that synchronous wait off the main actor so AppKit remains responsive.
        await Task.detached(priority:.utility) {
            guard let catalog=catalog ?? (try? ModelCatalog()) else { return Result() }
            var admitted:[DeviceCandidate]=[], rejected:[DeviceCandidate]=[]
            for device in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []) {
                let name=device.name ?? "Earbuds"
                guard let address=device.addressString else { continue }
                var advertised:[EarbudFamily:[String]]=[:]
                for family in EarbudFamily.allCases where family != .huawei {
                    let matches=family.classicServiceUUIDs.filter { device.getServiceRecord(for:uuid($0)) != nil }
                    if !matches.isEmpty { advertised[family]=matches }
                }
                let records = device.services as? [IOBluetoothSDPServiceRecord] ?? []
                let productIDs = BluetoothProductID.primaryRecords(in:records)
                let samsungID = advertised[.samsung] == nil ? .absent : SamsungProfile.advertisedIdentity(serviceClasses:
                    records.flatMap { record in
                        (record.getAttributeDataElement(1)?.getArrayValue() as? [IOBluetoothSDPDataElement] ?? []).compactMap {
                            $0.getUUIDValue()?.getWithLength(16).map { Data(referencing:$0) }
                        }
                    })
                let audio = (includingSystemAudio || !productIDs.isEmpty) && (
                    (device.deviceClassMajor == kBluetoothDeviceClassMajorAudio && [1,2,5,6,7,8,10,15].contains(Int(device.deviceClassMinor))) ||
                    [UInt16(0x110B),0x1108,0x111E].contains { device.getServiceRecord(for:IOBluetoothSDPUUID(uuid16:$0)) != nil })
                if device.deviceClassMajor == kBluetoothDeviceClassMajorPeripheral && !audio && advertised.isEmpty { continue }
                guard let candidate=candidate(name:name,address:address,connected:device.isConnected(),catalog:catalog,
                                              advertised:advertised,samsungID:samsungID,isAudio:audio,
                                              includingSystemAudio:includingSystemAudio,productIDs:productIDs,
                                              hasFastPairService:advertised[.nothing] != nil && device.getServiceRecord(for:uuid(NothingProfile.identityService)) != nil) else { continue }
                let sink=audioSinkServices.contains { device.getServiceRecord(for:uuid($0)) != nil }
                if admits(classOfDevice:device.classOfDevice,hasAudioSink:sink) { admitted.append(candidate) }
                else { rejected.append(candidate) }
            }
            return Result(admitted:admitted.sorted { $0.audioConnected == $1.audioConnected ? $0.name < $1.name : $0.audioConnected },
                          rejected:rejected.sorted { $0.name < $1.name })
        }.value
    }
    /// Automatic candidates only. Manual overrides are applied by the app.
    public static func paired(catalog:ModelCatalog?=nil,includingSystemAudio:Bool=false) async -> [DeviceCandidate] {
        await pairedDevices(catalog:catalog,includingSystemAudio:includingSystemAudio).admitted
    }
}
