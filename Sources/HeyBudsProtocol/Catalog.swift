// Model semantics ported from OppoPodsManager, GPL-3.0-or-later.
import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    public subscript(_ key: String) -> JSONValue { if case .object(let d) = self { return d[key] ?? .null }; return .null }
    public var text: String? { if case .string(let s) = self { return s }; return nil }
    public var int: Int? { if case .number(let n) = self, n.isFinite, n >= Double(Int.min), n < Double(Int.max) { return Int(n) }; return nil }
    public var elements: [JSONValue] { if case .array(let a) = self { return a }; return [] }
    public var enabled: Bool { if case .bool(let b) = self { return b }; return (int ?? 0) > 0 }

    static func read(from url: URL) throws -> JSONValue {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try JSONValue(foundationValue: object)
    }

    private init(foundationValue value: Any) throws {
        switch value {
        case let n as NSNumber:
            // JSONSerialization bridges both JSON booleans and numbers to NSNumber.
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let string as String: self = .string(string)
        case let dictionary as [String: Any]: self = .object(try dictionary.mapValues(Self.init(foundationValue:)))
        case let array as [Any]: self = .array(try array.map(Self.init(foundationValue:)))
        case is NSNull: self = .null
        default: throw ProtocolError.invalidPayload
        }
    }
}

public enum NoiseMode: String, CaseIterable, Codable, Sendable {
    case off, transparency, anc, smart, deep, medium, light, adaptive, wind, talkThru
    public var group: NoiseMode { [.smart,.deep,.medium,.light,.wind].contains(self) ? .anc : self }
    public static func from(type: Int) -> NoiseMode? {
        [1:.off,2:.transparency,3:.light,4:.deep,5:.anc,6:.smart,7:.smart,8:.medium,10:.adaptive][type]
    }
}
public struct NoiseOption: Identifiable, Equatable, Sendable {
    public let mode: NoiseMode
    public let writeBytes: [UInt8]
    public var payload: [UInt8] { [1,1] + writeBytes }
    public var id: NoiseMode { mode }
}
public struct EQPreset: Identifiable, Equatable, Sendable {
    public let id: UInt8
    public let chinese: String
    public let english: String
    public let minimumFirmware: Int?
    public func available(firmware:Int?) -> Bool { minimumFirmware.map { minimum in firmware.map { $0 >= minimum } ?? false } ?? true }
}
public struct FeatureDefinition: Identifiable, Equatable, Sendable {
    public let key: String
    public let switchID: UInt8
    public var id: String { key }
    public init(_ key: String, _ switchID: UInt8) { self.key = key; self.switchID = switchID }
}

public struct DeviceModel: Identifiable, Sendable {
    public let raw: JSONValue
    public let id: String
    public let name: String
    public let brand: String
    public let aliases: [String]
    public let noiseOptions: [NoiseOption]
    public let presets: [EQPreset]
    public var function: JSONValue { raw["function"] }
    public var family: EarbudFamily { EarbudFamily(rawValue:raw["protocolFamily"].text ?? "oppo") ?? .oppo }
    public var singleBattery: Bool { function["singleBattery"].enabled }
    public var unassignedEarbudBatteries:Bool { function["unassignedEarbudBatteries"].enabled }
    public var customEQMinimum: Int8 { Int8(exactly:function["customEqMinimum"].int ?? -6) ?? -6 }
    public var customEQMaximum: Int8 { Int8(exactly:function["customEqMaximum"].int ?? 6) ?? 6 }
    public var isT500: Bool { id == "066452" }
    public func reportedNoise(mask:UInt16) -> NoiseMode? {
        guard mask.nonzeroBitCount == 1,
              let value=function["noiseReportModes"][String(mask.trailingZeroBitCount)].text else { return nil }
        return NoiseMode(rawValue:value)
    }
    public var spatialModes: [UInt8] { function["spatialTypes"].elements.compactMap { $0.int.flatMap(UInt8.init(exactly:)) } }
    public var customEQFrequencies: [UInt16] {
        let f = function["customEqFrequency"].elements.compactMap { $0.int.flatMap(UInt16.init(exactly:)) }
        return f.isEmpty && function["customEqualizer"].enabled ? [62,250,1000,4000,8000,16000] : f
    }
    public var customEQMax: Int { function["customEqMax"].int ?? 3 }
    public var hasMultiDevice: Bool { function["multiDevicesConnect"].enabled || !function["multiConnectFunctions"].elements.isEmpty }
    public func hostOperationAvailable(_ functionType:String,firmware:Int?) -> Bool {
        let entries=function["multiConnectFunctions"].elements
        guard !entries.isEmpty else { return hasMultiDevice && !function["dualToggleOnly"].enabled }
        guard let entry=entries.first(where:{$0["functionType"].text == functionType}) else { return false }
        let minimum=entry["minFirmVersion"].int ?? 0
        return minimum == 0 || firmware.map { $0 >= minimum } == true
    }
    public var gameTypes: [UInt8] { function["gameSoundList"].elements.compactMap { $0["type"].int.flatMap(UInt8.init(exactly:)) }.filter { $0 > 0 } }
    public var gameBlocksSpatial: Bool { function["gameSoundMutexes"].elements.contains { $0.int == 1 } }
    public var gameBlocksEQ: Bool { function["gameSoundMutexes"].elements.contains { $0.int == 2 } }
    public var supportsGame: Bool { function["gameMode"].enabled || !gameTypes.isEmpty || function["gameEqualizer"].enabled }
    public var hasSpatialSound: Bool { spatialModes.isEmpty && (function["dolbyAtmos"].enabled || function["spatialSound"].enabled) }
    public var features: [FeatureDefinition] {
        let list: [(String,String,UInt8)] = [("wearDetection","wear",4),("vocalEnhance","voice",9),
            ("hearingEnhancement","hearing",0x0B),("multiDevicesConnect","dual",0x11),
            ("autoAnswerCalls","autoAnswer",0x12),
            ("windReduction","wind",0x1A),("longPowerMode","longBattery",0x17),("spineHealth","posture",0x22)]
        var result = list.filter { function[$0.0].enabled }.map { FeatureDefinition($0.1,$0.2) }
        if hasSpatialSound { result.append(FeatureDefinition("spatialSound",0x1B)) }
        return result
    }
}

public struct ModelCatalog: Sendable {
    public let models: [DeviceModel]
    private let systemBatteryProfiles: [String: SystemBatteryProfile]
    private let byID: [String: DeviceModel]
    private let byProductID: [String: DeviceModel]
    private let byName: [String: DeviceModel]
    private let overrideModelsByFamily: [EarbudFamily: [DeviceModel]]
    private static let automaticXiaomiIDs = Set(XiaomiProfile.allCases.map(\.modelID))
    private struct NameMatch: Sendable {
        let model: DeviceModel
        let name: String
        let aliases: [String]
        let tokens: Set<String>
    }
    private let fallbackNames: [NameMatch]
    public init() throws {
        let resourceBundle = Bundle.main.url(forResource:"HeyBuds_HeyBudsProtocol",withExtension:"bundle").flatMap(Bundle.init(url:)) ?? Bundle.module
        systemBatteryProfiles = try SystemBatteryProfile.load(from: resourceBundle)
        func resource(_ name: String) throws -> JSONValue {
            guard let file = resourceBundle.url(forResource: name, withExtension: "json") else { throw ProtocolError.invalidPayload }
            return try JSONValue.read(from: file)
        }
        let raw = try resource("DeviceModels"), enco = try resource("EncoDeckModels")
        let additions = try resource("OppoAdditions")
        let zh = try resource("EqModeNames")["mapping"], en = try resource("EqModeNames.en")["mapping"]
        var imported = (raw["whiteList"].elements + enco["whiteList"].elements + additions["whiteList"].elements).compactMap { entry -> DeviceModel? in
            guard let id = entry["id"].text, let name = entry["name"].text else { return nil }
            var noise: [NoiseOption] = []
            if id == "066452" {
                // MIT reference's T500 Pro captures, not the OPPO family's read/write mapping.
                let values:[(NoiseMode,UInt8)] = [(.off,1),(.transparency,2),(.smart,0x20),(.deep,8),(.medium,0x10),(.light,4)]
                noise = values.map { NoiseOption(mode:$0.0,writeBytes:[$0.1]) }
            } else {
                for parent in entry["function"]["noiseReductionMode"].elements {
                    guard let type = parent["modeType"].int, let mode = NoiseMode.from(type:type) else { continue }
                    let children = parent["childrenMode"].elements
                    let usesParent = mode != .anc && entry["function"]["noiseReportModes"] != .null
                    let nodes = !usesParent && children.count > 1 ? children : [parent]
                    for node in nodes {
                        guard let index = node["protocolIndex"].int, (0...15).contains(index),
                              let kind = node["modeType"].int, let leaf = NoiseMode.from(type:kind) else { continue }
                        // Upstream catalog holds bit indices, not bytes to write.
                        var bits = [UInt8](repeating:0,count:1 + index/8)
                        bits[index/8] = 1 << UInt8(index%8)
                        if !noise.contains(where: { $0.mode == leaf }) { noise.append(NoiseOption(mode:leaf,writeBytes:bits)) }
                    }
                }
            }
            let eqNodes=["equalizerMode","equalizerModeCompat","equalizerModeByVersion"].flatMap { entry["function"][$0].elements }
            var eqSeen:Set<UInt8>=[]
            let presets = eqNodes.compactMap { item -> EQPreset? in
                guard let number = item["protocolIndex"].int, let wire = UInt8(exactly:number), let type = item["modeType"].int else { return nil }
                // Retain mobile version conditions in raw JSON; don't claim a source baseline newer than Melody 16.8.1.
                if let required=item["minAppVersion"].int, required > 16_008_001 { return nil }
                guard eqSeen.insert(wire).inserted else { return nil }
                return EQPreset(id:wire,chinese:item["chinese"].text ?? zh[String(type)].text ?? "EQ \(wire)",english:item["english"].text ?? en[String(type)].text ?? "EQ \(wire)",minimumFirmware:item["minFirmVersion"].int)
            }
            return DeviceModel(raw:entry,id:id,name:name,brand:entry["brand"].text ?? "OPPO",
                aliases:entry["children"].elements.compactMap { $0["name"].text },noiseOptions:noise,presets:presets)
        }
        imported = imported.map(OppoRevisions.enrich)
        let revisions = try resource("BrandRevisions")
        for name in ["BrandRevisions","MigratedModels","SonyModels","ExpansionModels","DesktopModels","DesktopRevisions","XiaomiModels","AccessoryModels","BaseusModels"] {
            let migrated = try name == "BrandRevisions" ? revisions : resource(name)
            for entry in migrated["models"].elements {
                let updated = entry.withBrandRevision(revisions["revisions"][entry["id"].text ?? ""])
                guard let model=DeviceModel.migrated(updated) else { throw ProtocolError.invalidPayload }
                imported.append(model)
            }
        }
        models=imported
        overrideModelsByFamily = Dictionary(grouping: models.filter(Self.allowsOverride), by: \.family)
            .mapValues { $0.sorted { $0.name < $1.name } }
        var ids:[String:DeviceModel]=[:]
        var products:[String:DeviceModel]=[:]
        var names:[String:DeviceModel]=[:]
        for model in models {
            guard ids.updateValue(model, forKey:model.id) == nil else { throw ProtocolError.invalidPayload }
            let productID = model.id.lowercased()
            if products[productID] == nil { products[productID]=model }
            for name in [model.name]+model.aliases {
                let key=EarbudFamily.normalize(name)
                if names[key] == nil { names[key]=model }
            }
        }
        byID=ids; byProductID=products; byName=names
        let fallbackModels = models.filter { [.vivo,.huawei,.edifier].contains($0.family) && !$0.raw["exactIdentity"].enabled }
        fallbackNames=fallbackModels.sorted { $0.name.count > $1.name.count }.map { model in
            return NameMatch(model:model,name:EarbudFamily.normalize(model.name),
                aliases:model.aliases.map(EarbudFamily.normalize),tokens:Set(model.aliases.map { $0.lowercased() }))
        }
    }
    public func model(productID: String?, name: String, override: String? = nil) -> DeviceModel? {
        // A shared product code alone cannot resolve the hardware. A manual
        // selection is not independent evidence of the identity either.
        if let code=productID?.uppercased(),let candidates=OppoRevisions.shared[code] {
            guard let exact=byName[EarbudFamily.normalize(name)], candidates.contains(exact.id) else { return nil }
            return exact
        }
        if let code=productID?.uppercased(),OppoRevisions.readOnly.contains(code) { return byID[code] }
        if let override, let model=byID[override] { return model }
        if let productID { return byProductID[productID.lowercased()] }
        // Match longest names first: FreeBuds Pro must not capture Pro 2/3/4/5.
        let normalized=EarbudFamily.normalize(name)
        if let exact=byName[normalized] { return exact }
        if let xiaomi=XiaomiProfile.named(name) { return byID[xiaomi.modelID] }
        if let samsung=SamsungProfile.named(name) { return byID[samsung.modelID] }
        if let bose=BoseProfile.named(name) { return byID[bose.modelID] }
        if let nothing=NothingProfile.named(name) { return byID[nothing.modelID] }
        if let soundcore=SoundcoreProfile.named(name) { return byID[soundcore.modelID] }
        if let sennheiser=SennheiserProfile.named(name) { return byID[sennheiser.modelID] }
        if let jbl=JBLProfile.named(name) { return byID[jbl.modelID] }
        let tokens=Set(name.lowercased().split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init))
        // Permit a user suffix in parentheses, never an extra model digit or variant.
        let baseName = name.last == ")" ? EarbudFamily.normalize(String(name.prefix { $0 != "(" })) : normalized
        return fallbackNames.first { match in
            switch match.model.family {
            case .vivo:
                if match.name.hasPrefix("vivotws5") {
                    return ([match.name]+match.aliases).contains(baseName)
                }
                return !tokens.isDisjoint(with:match.tokens) || normalized.contains(match.name)
            case .huawei: return !match.model.id.hasPrefix("honor:") && ([match.name]+match.aliases).contains(baseName)
            case .edifier:
                if normalized.contains("w200bt") { return match.name == "w200bt" && ["edifierw200bt","漫步者w200bt"].contains(normalized) }
                guard match.name == "w820nb" else { return false }
                return ["","edifier","漫步者"].contains { prefix in
                    baseName == prefix+"w820nb" || baseName == prefix+"w820nbplus"
                }
            default:return false
            }
        }?.model
    }
    public func systemBatteryProfile(named name: String) -> SystemBatteryProfile? {
        systemBatteryProfiles[name.lowercased()]
    }

    public func model(id: String) -> DeviceModel? { byID[id] }

    public func model(productID: String?, name: String, override: String? = nil, matching family: EarbudFamily?) -> DeviceModel? {
        guard let match = model(productID: productID, name: name, override: override),
              family == nil || match.family == family else { return nil }
        return match
    }

    private static func allowsOverride(_ model: DeviceModel) -> Bool {
        model.family.allowsModelOverride && !model.raw["exactIdentity"].enabled && !automaticXiaomiIDs.contains(model.id)
    }

    public func overrideModels(for family: EarbudFamily) -> [DeviceModel] {
        overrideModelsByFamily[family] ?? []
    }

    public func family(name:String, override:String?=nil) -> EarbudFamily? {
        // Model overrides select capabilities, never the wire protocol.
        model(productID:nil,name:name)?.family ?? EarbudFamily.detect(name)
    }
    public func validOverride(_ id:String?,family:EarbudFamily?) -> String? {
        guard let id, let model = byID[id], model.family == family, Self.allowsOverride(model) else { return nil }
        return id
    }
    public func routingFamily(name:String,services:Set<EarbudFamily>) -> EarbudFamily? {
        // A proprietary service is stronger evidence than a personal nickname.
        // Standard SPP alone cannot identify Huawei.
        if !services.isDisjoint(with: [.baseus, .qcy]) {
            guard let named = family(name: name), [.baseus, .qcy].contains(named),
                  services.subtracting([.huawei]) == [named] else { return nil }
            return named
        }
        if services.contains(.rose) {
            // The MK2 service is also a member of the Soundcore UUID range.
            // It is not proof of either brand, even when there is no other service.
            let other = services.subtracting([.huawei, .soundcore, .rose])
            guard other.isEmpty, let named = family(name: name), named == .rose || named == .soundcore else { return nil }
            return named
        }
        let specific=services.subtracting([.huawei,.soundcore])
        if specific.count == 1 { return specific.first }
        let named=family(name:name)
        if specific.isEmpty { return named }
        return named.flatMap { specific.contains($0) ? $0 : nil }
    }
}
