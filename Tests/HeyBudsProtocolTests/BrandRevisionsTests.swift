import Foundation
import Testing
@testable import HeyBudsProtocol

@Test func brandRevisionsKeepNearNamesSeparate() throws {
    let catalog = try ModelCatalog()
    func named(_ name:String) -> DeviceModel? { catalog.model(productID:nil,name:name) }
    #expect(named("FreeBuds 7")?.noiseOptions.map(\.mode) == [.off,.anc,.transparency])
    #expect(named("FreeBuds 7i")?.id == "huawei:FreeBuds7I")
    #expect(named("FreeBuds 7 Lite") == nil)
    #expect(named("HUAWEI FreeBuds 6")?.noiseOptions.contains(where:{ $0.mode == .transparency }) == false)
    #expect(named("HUAWEI FreeBuds 6i")?.id == "huawei:FreeBuds6I")
    #expect(named("FreeBuds 4E")?.presets.map(\.id) == [1,2,3])
    #expect(named("FreeBuds 5")?.presets.map(\.id) == [1,2,3,9])
    #expect(named("FreeClip")?.presets.map(\.id) == [5,1,2,9])
    #expect(named("FreeClip")?.features.map(\.key) == ["wear","dual"])
    #expect(named("FreeBuds Pro 4")?.noiseOptions.map(\.mode) == [.off,.anc,.transparency])
    #expect(named("FreeBuds 7i")?.hasMultiDevice == true)
    #expect(named("荣耀Earbuds S2")?.hasMultiDevice == false)
    #expect(named("荣耀Earbuds X10 Pro")?.hasMultiDevice == true)
    #expect(named("HONOR CHOICE Earbuds X5 Pro") == nil)
    #expect(named("Free Pro") == nil)
    #expect(named("漫步者•花再 Free Pro 2") == nil)
    #expect(named("花再 Free Pro")?.noiseOptions.map(\.mode) == [.anc,.transparency])
    #expect(named("W200BT+")?.noiseOptions.isEmpty == true)
    #expect(named("W200BT Plus 2") == nil)
    #expect(named("EDIFIER W200BT")?.noiseOptions.isEmpty == false)
    #expect(EarbudFamily.vivo.transportKinds(for:"vivo TWS 5e") == ["RFCOMM"])
    #expect(EarbudFamily.vivo.transportKinds(for:"vivo TWS 5") == ["RFCOMM","BLE"])
}

@Test func strictBrandResponsesAndPreservedState() throws {
    let catalog = try ModelCatalog()
    let pro = try #require(catalog.model(id:"edifier:182"))
    var state = DeviceState()
    #expect(BrandState.apply(BrandFrame(0xCC,[2,6]),model:pro,to:&state))
    for bad in [BrandFrame(0xD0,[0]),BrandFrame(0xD0,[20,30]),BrandFrame(0xCC,[1,6]),BrandFrame(0xCC,[3,9]),
                BrandFrame(0xD5,[4]),BrandFrame(8,[2]),BrandFrame(8,[1,0])] {
        #expect(!BrandState.apply(bad,model:pro,to:&state))
    }
    #expect(state.noise == .anc && state.eq == nil && state.switches.isEmpty)
    let x10 = try #require(catalog.model(id:"honor:earbuds-x10-pro"))
    #expect(BrandState.apply(BrandFrame(0x2B2E,[1,1,1]),model:x10,to:&state))
    #expect(!BrandState.apply(BrandFrame(0x2B2F,[1,1,0]),model:x10,to:&state))
    #expect(!BrandState.apply(BrandFrame(0x2B2E,[1,1,0,1,1,0]),model:x10,to:&state))
    #expect(state.switches[17] == true)
    let x5s = try #require(catalog.model(id:"honor:choice-x5s-pro"))
    #expect(!BrandState.apply(BrandFrame(0x2B2A,[1,2,1,1]),model:x5s,to:&state))
    #expect(!BrandState.apply(BrandFrame(0x0127,[2,3,101,88,9]),model:x5s,to:&state))
    #expect(BrandState.apply(BrandFrame(0x0127,[2,3,72,88,0,3,3,100,100,0]),model:x5s,to:&state))
    #expect(state.batteries[.left]?.charging == false && state.batteries[.enclosure] == nil)
}

@Test func edifierBESAndVivoGATTBoundaries() throws {
    let frame = BrandFrame(0xC1,[27,4])
    #expect(Array(try W830Codec.encode(frame)) == [0xAA,0xEC,0xC1,0,2,0xBE,0xA1,0xB8])
    var reply = Array(try W830Codec.encode(BrandFrame(0xCC,[27,5,3])))
    reply[0] = 0xBB
    reply[reply.count-1] = reply.dropLast().reduce(UInt8(0),&+)
    for split in 0...reply.count {
        var codec = W830Codec()
        let first = codec.feed(Data(reply.prefix(split)))
        let rest = codec.feed(Data(reply.dropFirst(split)))
        #expect(first + rest == [BrandFrame(0xCC,[27,5,3])])
    }
    var codec = W830Codec()
    reply[5] ^= 1
    #expect(codec.feed(Data(reply)).isEmpty)
    #expect(BrandFrameCodec.vivoPacket(BrandFrame(0x0230,[0])) == Data([0,27,2,48,0]))
    #expect(BrandFrameCodec.vivoNotification(Data([0,10,130,7,0])).isEmpty)
    #expect(BrandFrameCodec.vivoNotification(Data([0,27,129,48,0])).isEmpty)
}

@Test func revisedModelsRejectLookalikesAndPartialReports() throws {
    let catalog = try ModelCatalog()
    for label in ["FreeBuds 50", "FreeBuds 4E Lite", "HUAWEI FreeBuds 7i Max", "FreeBuds Pro 9",
                  "EDIFIER W820NB Max", "EDIFIER unknown", "vivo TWS 5 Max", "HONOR vivo TWS 5"] {
        #expect(catalog.model(productID:nil,name:label) == nil)
    }
    for label in ["FreeBuds 4E", "FreeBuds 5", "FreeBuds 3", "FreeBuds 7i"] {
        #expect(catalog.model(productID:nil,name:label+" (test)")?.id == catalog.model(productID:nil,name:label)?.id)
    }
    let vivo = try #require(catalog.model(id:"vivo:194"))
    var state = DeviceState()
    #expect(BrandState.apply(BrandFrame(0x8207,[0,48,32,255,0]),model:vivo,to:&state,vivoGATT:true))
    for bad: [UInt8] in [[0,255,255,255,0],[0,99,101,30,0],[0,80,70,0]] {
        #expect(!BrandState.apply(BrandFrame(0x8207,bad),model:vivo,to:&state,vivoGATT:true))
    }
    #expect(state.batteries[.left]?.percent == 48 && state.batteries[.right]?.percent == 32)
    let huawei = try #require(catalog.model(productID:nil,name:"FreeBuds 7i"))
    #expect(!BrandState.apply(BrandFrame(0x2B03,[8,1,1,9,2,1,0]),model:huawei,to:&state))
    #expect(state.placement.isEmpty)
    for bad: [UInt8] in [[2,2,0,1],[2,1,0,127,1,1],[2,1,0,3,1,1]] {
        #expect(BrandState.huaweiHost(bad) == nil)
    }
    let w830 = try #require(catalog.model(productID:nil,name:"W830NB"))
    #expect(BrandState.apply(BrandFrame(0xCC,[27,5,9]),model:w830,to:&state))
    #expect(state.edifierAmbient == 3)
    #expect(BrandState.apply(BrandFrame(0xCC,[27,1]),model:w830,to:&state))
    #expect(state.edifierAmbient == nil)
}
