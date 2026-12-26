import Foundation
import IOBluetooth
import HeyBudsProtocol

public enum TransportEvent { case data(Data), closed(String?) }
public enum TransportFailure: Error, LocalizedError, Equatable {
    case unavailable(String)
    case ambiguousPeer
    /// A control-channel open did not finish in time. Kept distinct from
    /// `unavailable` so callers can describe the usual causes instead of
    /// matching an English message.
    case timedOut
    /// Reopening a stale control channel on the same Bluetooth link can loop indefinitely.
    case rfcommStalled(status: Int32?)
    public var errorDescription: String? {
        switch self {
        case .ambiguousPeer: return "More than one Bluetooth device matches this model"
        case .unavailable(let reason):return reason
        case .timedOut:return "Control service connection timed out"
        case .rfcommStalled:return "Bluetooth control connection stalled"
        }
    }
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
/// Arm a reply matcher only when the final fragment is about to reach the
/// SDK. A notification can arrive before write completion, but a notification
/// while waiting for BLE capacity cannot answer this request.
@MainActor protocol BLESubmitting: EarbudTransport {
    func submit(_ bytes: Data, willWrite: () throws -> Void) async throws
}
extension EarbudTransport {
    func sendRequest(_ bytes: Data, willWrite: () throws -> Void) async throws {
        if let link = self as? any BLESubmitting {
            try await link.submit(bytes, willWrite: willWrite)
        } else {
            try willWrite()
            try await send(bytes)
        }
    }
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
    public enum Visibility: Equatable, Sendable { case automatic, unknown, nonAudio }
    public var visibility:Visibility = .automatic
    /// Check after merging Core Audio. A Bluetooth link alone is not an audio route.
    public var automaticallyVisible:Bool {
        switch visibility {
        case .automatic: return true
        case .unknown: return audioRoute != nil
        case .nonAudio: return false
        }
    }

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
    /// Diagnostic hints only. Never used to select a protocol or enable a write.
    public internal(set) var advertisedControlFamilies: Set<EarbudFamily> = []
    /// A dedicated SDP endpoint permits a user-initiated read, never a write.
    package var localServices: [LocalService] = []
    package var blePeer: String?
    package var permitsVendorBLE = true
    package var ambiguousBLE = false
    package func stillMatchesCompanion(_ original: Self) -> Bool {
        guard audioConnected, !ambiguousBLE, !systemAudioOnly, id == original.id,
              classicAddress == original.classicAddress, name == original.name, family == original.family,
              advertisedModelID == original.advertisedModelID, protocolName == original.protocolName else { return false }
        if family == .vivo {
            return permitsVendorBLE && advertisedControlFamilies.isSubset(of: [.vivo])
        }
        return permitsVendorBLE && advertisedControlFamilies.isEmpty
    }
    /// Some earbuds use a different, but fixed, advertising name on BLE.
    /// Group those aliases before filtering out hidden Classic devices.
    package var bleNameKey: String {
        if Px8S2Protocol.matches(name) { return Px8S2Protocol.modelID }
        if let model = BaseusProfile.named(name) { return model.modelID }
        if let model = QCYProfile.named(name) { return model.modelID }
        if let model = JBLProfile.named(name), model.usesBLE { return model.modelID }
        return name.folding(options: .caseInsensitive, locale: nil)
    }
    package var audioServices: [String] = []
    public var audioRoute:BluetoothAudioRoute?
    public init(id: String, name: String, audioConnected: Bool, classicAddress: String?, family:EarbudFamily?=nil,controlServiceUUID:String?=nil,
                protocolName:String?=nil, advertisedModelID:String?=nil, systemAudioOnly:Bool=false, audioRoute:BluetoothAudioRoute?=nil, hasFastPairService:Bool=false,
                visibility:Visibility = .automatic) {
        self.id=id; self.name=name; self.audioConnected=audioConnected; self.classicAddress=classicAddress;self.family=family;self.controlServiceUUID=controlServiceUUID
        self.protocolName=protocolName ?? name; self.advertisedModelID=advertisedModelID; self.systemAudioOnly=systemAudioOnly; self.audioRoute=audioRoute
        self.hasFastPairService=hasFastPairService; self.visibility=visibility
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
    /// Only unknown classes need an SDP lookup. Phones can advertise the Audio
    /// service bit, so always use the major class before checking sink profiles.
    nonisolated static func visibility(classOfDevice:UInt32,hasAudioSink:@autoclosure () -> Bool) -> DeviceCandidate.Visibility {
        switch (classOfDevice >> 8) & 0x1F {
        case 0x04: return .automatic
        case 0x00, 0x1F: return hasAudioSink() ? .automatic : .unknown
        default: return .nonAudio
        }
    }
    nonisolated static func candidate(name:String,address:String,connected:Bool,catalog:ModelCatalog,
                                      advertised:[EarbudFamily:[String]],samsungID:SamsungProfile.AdvertisedIdentity,
                                      isAudio:Bool,includingSystemAudio:Bool,productIDs:Set<BluetoothProductID> = [],hasFastPairService:Bool=false,
                                      uniqueAirProSPP:Bool=false) -> DeviceCandidate? {
        let services=Set(advertised.keys)
        let hardwareSamsung = services.contains(.samsung) && samsungID != .absent
        let product=productIDs.first
        let hardwareFamily=product?.family
        var hardwareModelID=product?.modelID
        if hardwareSamsung, case .model(let profile)=samsungID { hardwareModelID=profile.modelID }
        let family=hardwareFamily ?? (hardwareSamsung ? .samsung : catalog.routingFamily(name:name,services:services))
        let protocolName=hardwareModelID.flatMap { catalog.model(id:$0)?.name } ?? (hardwareFamily == .sony ? "" : name)
        let available=family.flatMap { advertised[$0] } ?? []
        var service=family?.serviceUUID(for:protocolName,among:available)
        if family == .oppo {
            // Only choose between vendor endpoints actually present. A plain
            // SPP record is never evidence of brand, including during setup.
            if available.count > 1, let preferred = catalog.model(productID: nil, name: protocolName, matching: .oppo)?.raw["uuid"].text,
               available.contains(preferred), EarbudFamily.oppo.classicServiceUUIDs.contains(preferred) {
                service = preferred
            }
            if uniqueAirProSPP, services.isEmpty, productIDs.isEmpty, !hasFastPairService,
               EarbudFamily.normalize(name) == "realmebudsairpro" {
                service = EarbudFamily.standardSPP
            }
        }
        var systemOnly = family == nil
        if productIDs.count > 1 || (hardwareFamily != nil && (hardwareSamsung || (!services.isEmpty && available.isEmpty))) {
            systemOnly = true
        } else if advertised[.oppo]?.contains(EarbudFamily.opoAlternate) == true,
                  !services.subtracting([.oppo, .huawei]).isEmpty {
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
        } else if let family, [.google,.bose,.nothing,.jbl,.soundcore,.rose,.earfun,.baseus,.qcy].contains(family) {
            systemOnly = catalog.model(productID:nil,name:protocolName,matching:family) == nil
        } else if available.isEmpty, isAudio, catalog.model(productID:nil,name:protocolName,matching:family) == nil {
            systemOnly = true
        }
        guard !systemOnly || (includingSystemAudio && (isAudio || !services.isEmpty)) else { return nil }
        guard hardwareFamily == nil || isAudio || !services.isEmpty else { return nil }
        var result = DeviceCandidate(id:address,name:name,audioConnected:connected,classicAddress:address,
                               family:systemOnly ? nil : family,controlServiceUUID:systemOnly ? nil : service,
                               protocolName:systemOnly ? name : protocolName,advertisedModelID:systemOnly ? nil : hardwareModelID,
                               systemAudioOnly:systemOnly,hasFastPairService:hasFastPairService)
        result.advertisedControlFamilies = services.subtracting([.huawei, .soundcore, .rose])
        if family == .rose && !systemOnly { result.advertisedControlFamilies.insert(.rose) }
        result.permitsVendorBLE = !services.contains(.rose) && hardwareFamily == nil && !hardwareSamsung && productIDs.count <= 1
        let direct = result.advertisedControlFamilies
        if !services.contains(.rose), productIDs.count <= 1, hardwareFamily == nil, !hardwareSamsung, direct.count == 1,
           let only = direct.first, let endpoints = advertised[only], !endpoints.isEmpty {
            let routes = LocalService.allCases.filter { !$0.isBLE && $0.family == only && endpoints.contains($0.uuid) }
            if routes.count == endpoints.count { result.localServices.append(contentsOf: routes) }
        }
        if hasFastPairService { result.localServices.append(.fastPair) }
        return result
    }
    private nonisolated static func airProServiceIsUnique(_ records: [IOBluetoothSDPServiceRecord]) -> Bool {
        let classes = records.flatMap { record in
            (record.getAttributeDataElement(1)?.getArrayValue() as? [IOBluetoothSDPDataElement] ?? []).compactMap {
                $0.getUUIDValue()?.getWithLength(16).map { Data(referencing: $0) }
            }
        }
        let standard = Data(referencing: uuid(EarbudFamily.standardSPP))
        return classes.filter { $0 == standard }.count == 1 &&
            classes.allSatisfy { $0.count == 16 && $0.dropFirst(4) == standard.dropFirst(4) }
    }
    /// Keep every paired identity for manual selection, including devices with
    /// incomplete service records. Apply visibility only after route enrichment.
    public static func pairedDevices(catalog:ModelCatalog?=nil) async -> [DeviceCandidate] {
        // IOBluetooth may wait for its CoreBluetooth coordinator to initialize.
        // Keep that synchronous wait off the main actor so AppKit remains responsive.
        await Task.detached(priority:.utility) {
            guard let catalog=catalog ?? (try? ModelCatalog()) else { return [DeviceCandidate]() }
            var devices:[DeviceCandidate]=[]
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
                // Air Pro has a documented plain SPP variant. Require an
                // unambiguous SPP record and no other vendor service classes.
                let airProSPP = advertised.isEmpty && EarbudFamily.normalize(name) == "realmebudsairpro" &&
                    airProServiceIsUnique(records)
                // Keep a system-audio fallback even when no profile is recognized.
                guard var deviceInfo=candidate(name:name,address:address,connected:device.isConnected(),catalog:catalog,
                                               advertised:advertised,samsungID:samsungID,isAudio:true,
                                               includingSystemAudio:true,productIDs:productIDs,
                                               hasFastPairService:device.getServiceRecord(for:uuid(NothingProfile.identityService)) != nil,
                                               uniqueAirProSPP:airProSPP) else { continue }
                // A2DP Sink, Headset and Hands-Free. Source/AG profiles don't count.
                deviceInfo.visibility=visibility(classOfDevice:device.classOfDevice,hasAudioSink:
                    [UInt16(0x110B),0x1108,0x111E].contains { device.getServiceRecord(for:IOBluetoothSDPUUID(uuid16:$0)) != nil })
                if deviceInfo.visibility != .nonAudio && deviceInfo.audioConnected {
                    for (id, label): (UInt16, String) in [(0x110B,"A2DP"), (0x111E,"HFP"), (0x1108,"HSP"), (0x110E,"AVRCP")] {
                        if device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: id)) != nil { deviceInfo.audioServices.append(label) }
                    }
                }
                devices.append(deviceInfo)
            }
            return devices.sorted { $0.audioConnected == $1.audioConnected ? $0.name < $1.name : $0.audioConnected }
        }.value
    }
    /// Automatic candidates only. Manual overrides are applied by the app.
    public static func paired(catalog:ModelCatalog?=nil,includingSystemAudio:Bool=false) async -> [DeviceCandidate] {
        await pairedDevices(catalog:catalog).filter { $0.automaticallyVisible && (includingSystemAudio || !$0.systemAudioOnly) }
    }
    /// Refresh the selected, already paired audio accessory only. Never scan
    /// channel numbers or infer an endpoint from an editable Bluetooth name.
    package static func refreshServices(address: String) async -> Bool {
        guard let device = IOBluetoothDevice(addressString: address), device.isPaired(), device.isConnected() else { return false }
        let previous = device.getLastServicesUpdate()
        guard device.performSDPQuery(nil) == kIOReturnSuccess else { return false }
        for _ in 0..<40 {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return false }
            guard device.isConnected() else { return false }
            if let next = device.getLastServicesUpdate(), next != previous { return true }
        }
        return false
    }
}
