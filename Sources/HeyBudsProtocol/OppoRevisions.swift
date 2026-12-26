// Model-specific protocol facts from spizganed/QuickBuds 4c593a3,
// docs/OPPO-PROTOCOL.md §§3,14–18,21, docs/MODELS.md and models.json.
// Independently implemented. Keep the imported Melody catalog intact.
import Foundation

package enum OppoRevisions {
    package static let readOnly:Set<String> = ["06F450","067852"]
    package static let deviceCounter:Set<String> = ["061412","062812","064412","8CD10F"]
    package static let alternateHeader:Set<String> = ["061412","062812","065052","065852"]
    package static let gestures:Set<String> = ["062812","064412"]
    package static let shared:[String:Set<String>] = [
        "060020":["061412","49074B"], "200006":["8CD10F","061012"],
        "060C12":["064810","060C12","061C12","064410"], "062414":["062414","062012"],
        "101C06":["060812","1B5374","693878"]
    ]
    private static let plain:Set<String> = ["8CD10F","050812","062412","065452","065852"]
    private static let levels:Set<String> = ["061C12","062012","063012","063412","064812","064C12",
                                              "066812","066C12","051412","063C12","067852"]
    private static let dual:Set<String> = ["060812","063012","063412","064812","064C12","066812","066C12",
        "050812","051412","063C12","066452","065452","065052","065852","067814","06E410"]
    private static let eq:Set<String> = ["061012","062012","063012","063412","064812","064C12","066812",
        "050812","051412","063C12","062412","067052","066452","065C12","065452","065052","065852"]
    private static let game:Set<String> = [
        "050812","051412","060812","061412","061812","062012","062412","062812","063012","063412",
        "063C12","064812","064C12","065052","065452","065852","066452","066812","066C12","067052","8CD10F",
        "062410","064810","065C10","066010","067010","050C14","061014","062414","062C14","064414",
        "065014","065414","065854"
    ]
    private static let wind:Set<String> = ["062012","063012","063412","063C12","064812","064C12",
                                           "066452","066812","051412","065414"]
    private static let spatial:Set<String> = ["050812","051412","062412","063012","063C12","064812",
                                               "064C12","065452","065C12","066452","066812","066C12"]

    static func enrich(_ model:DeviceModel) -> DeviceModel {
        let id=model.id
        guard case var .object(raw)=model.raw, case var .object(function)=model.function else { return model }
        var options=model.noiseOptions, presets=model.presets
        if plain.contains(id) || levels.contains(id) {
            function["realmeNoise"] = .bool(true)
            options = [.init(mode:.off,writeBytes:[1]),.init(mode:.transparency,writeBytes:[2])]
            if plain.contains(id) { options.append(.init(mode:.anc,writeBytes:[8])) }
            else {
                if id != "063C12" { options.append(.init(mode:.smart,writeBytes:[32])) }
                options += [.init(mode:.deep,writeBytes:[8]),.init(mode:.medium,writeBytes:[16]),.init(mode:.light,writeBytes:[4])]
            }
        } else if id == "067814" {
            function["spineHealth"] = .number(2)
            options = [.init(mode:.off,writeBytes:[1]),.init(mode:.transparency,writeBytes:[4]),
                       .init(mode:.smart,writeBytes:[128]),.init(mode:.deep,writeBytes:[16]),
                       .init(mode:.medium,writeBytes:[32]),.init(mode:.light,writeBytes:[64]),
                       .init(mode:.adaptive,writeBytes:[0,8])]
            let reports = ["0":"off","3":"off","1":"anc","2":"transparency","8":"transparency",
                           "4":"deep","5":"medium","6":"light","7":"smart",
                           "11":"adaptive","12":"adaptive","13":"adaptive","14":"adaptive"]
            function["noiseReportModes"] = .object(reports.mapValues(JSONValue.string))
        }
        // Flat trees on these OnePlus models use the same bit for SET and
        // report. In particular 08 on Buds Z2 is deep, not the Buds 4 off bit.
        if ["061014","062414","065014","050C14"].contains(id) {
            var reports=[String:JSONValue]()
            for option in options where option.writeBytes.count == 1 {
                let mask=option.writeBytes[0]
                if mask.nonzeroBitCount == 1 {
                    reports[String(mask.trailingZeroBitCount)] = .string(option.mode.rawValue)
                }
            }
            function["noiseReportModes"] = .object(reports)
        }
        if eq.contains(id) {
            let names=[("自然均衡","Nature Balance"),("低音增强","Bass Boost"),
                       ("清晰人声","Clear Vocals"),("清澈低音","Clear Bass")]
            presets=names.enumerated().map { index,pair in
                EQPreset(id:UInt8(index),chinese:pair.0,english:pair.1,minimumFirmware:nil)
            }
        }
        if dual.contains(id) {
            function["multiDevicesConnect"] = .bool(true)
            function["dualToggleOnly"] = .bool(true)
        }
        if game.contains(id) { function["gameMode"] = .bool(true) }
        if wind.contains(id) { function["windReduction"] = .bool(true) }
        if spatial.contains(id) { function["spatialSound"] = .bool(true) }
        if ["062410","06EC10"].contains(id) { function["findDevice"] = .bool(true) }
        if ["060C12","060812"].contains(id) { function["wearDetection"] = .bool(true) }
        if ["050812","051412","050C14"].contains(id) { function["singleBattery"] = .bool(true) }
        if id == "065452" { function["wearDetection"] = .bool(false) }
        if options == model.noiseOptions && presets == model.presets && JSONValue.object(function) == model.function && !OppoRevisions.readOnly.contains(id) && !gestures.contains(id) {
            return model
        }
        raw["oppoRevision"] = .bool(true)
        raw["function"] = .object(function)
        return DeviceModel(raw:.object(raw),id:id,name:model.name,brand:model.brand,aliases:model.aliases,
                           noiseOptions:options,presets:presets)
    }
}

extension DeviceModel {
    package var isOppoRevision:Bool { raw["oppoRevision"].enabled }
    package var usesScopedOppoControls:Bool {
        isOppoRevision && (name.hasPrefix("realme ") || ["067814","06E410"].contains(id))
    }
    package var realmeNoise:Bool { function["realmeNoise"].enabled }
}

extension OppoRevisions {
    // Buds 4 reports per-event subscription results (QuickBuds §8).
    // This is setup metadata only, never proof of a user setting.
    package static func subscriptionAck(_ bytes:[UInt8], request:[UInt8]) -> Bool {
        guard let count=request.first, count > 0, request.count == 1+Int(count),
              bytes.count == 2+2*Int(count), bytes.starts(with:[1,count]) else { return false }
        return request.dropFirst().enumerated().allSatisfy { index,id in
            bytes[2+2*index] == id && bytes[3+2*index] == 0
        }
    }

    // A device counter is usable only with a single in-flight, typed exchange.
    // Validate the whole record, including the switch id and returned table.
    package static func validReply(_ frame:OPOFrame, request:[UInt8], model:DeviceModel) -> Bool {
        let p=frame.payload
        if frame.command == 0x8205 && subscriptionAck(p,request:request) { return true }
        guard p.first == 0 else { return p.count == 1 }
        switch frame.command {
        case 0x8100: return (2...17).contains(p.count)
        case 0x8103: return p.count == 4
        case 0x8105: return p.count > 2 && String(bytes:p.dropFirst(2),encoding:.utf8) != nil
        case 0x8106,0x8109:
            guard p.count >= 4, (1...3).contains(p[1]), p.count == 2+2*Int(p[1]) else { return false }
            var seen=Set<UInt8>()
            for i in stride(from:2,to:p.count,by:2) {
                guard (1...3).contains(p[i]), seen.insert(p[i]).inserted,
                      frame.command == 0x8106 ? p[i+1] & 0x7f <= 100 : p[i+1] <= 7 else { return false }
            }
            return true
        case 0x810C:
            var sample=DeviceState()
            sample.apply(frame,model:model)
            return request == [1,1] && sample.noise != nil
        case 0x810D: return request.count == 2 && request[0] == 1 && p.count == 4 && p[1] == 1 && p[2] == request[1] && p[3] <= 1
        case 0x8108: return gestures.contains(model.id) && request.isEmpty && gestureTable(p) != nil
        case 0x8200: return p.count >= 2 && p.count == Int(p[1])+2
        case 0x8201,0x8205,0x8401,0x8403,0x8404: return p == [0]
        default: return false
        }
    }

    package static func gestureTable(_ payload:[UInt8]) -> [GestureEntry]? {
        guard let entries=FeatureCodec.gestures(payload), !entries.isEmpty,
              payload.count == 2+4*entries.count, Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ [1,2,4].contains($0.side) && $0.mode == 1 && (1...6).contains($0.gesture) })
        else { return nil }
        return entries
    }
}
