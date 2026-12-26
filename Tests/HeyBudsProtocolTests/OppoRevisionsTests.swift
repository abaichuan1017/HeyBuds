import Foundation
import Testing
@testable import HeyBudsProtocol

@Test func oppoSharedProductsRequireCorroboration() throws {
    let catalog=try ModelCatalog()
    for (product,ids) in OppoRevisions.shared {
        #expect(catalog.model(productID:product,name:"My earbuds") == nil)
        #expect(catalog.model(productID:product,name:"FreeBuds 7",override:ids.first) == nil)
        for id in ids {
            let model=try #require(catalog.model(id:id))
            #expect(catalog.model(productID:product.lowercased(),name:model.name,override:"066452")?.id == id)
        }
    }
    for code in ["067852","06F450"] {
        #expect(catalog.model(productID:code,name:"realme Buds T500 Pro",override:"066452")?.id == code)
    }
    #expect(catalog.model(id:"066452")?.isT500 == true)
    #expect(catalog.model(id:"067452")?.isT500 == false)
    #expect(catalog.model(id:"067852")?.isT500 == false)
}

@Test func revisedOppoRecordsOnlyExposeEvidencedControls() throws {
    let catalog=try ModelCatalog()
    let revised=catalog.models.filter(\.isOppoRevision)
    #expect(revised.count == 44)
    #expect(revised.filter { $0.realmeNoise && $0.id != "067852" }.count == 15)
    #expect(revised.filter { $0.function["dualToggleOnly"].enabled }.count == 16)
    #expect(revised.filter { $0.name.hasPrefix("realme") && $0.presets.map(\.id) == [0,1,2,3] }.count == 17)
    for id in ["067814","06E410"] {
        let model=try #require(catalog.model(id:id))
        #expect(model.features.contains(FeatureDefinition("dual",0x11)))
        #expect(!model.hostOperationAvailable("connectDisconnectDevice",firmware:999))
        #expect(model.noiseOptions.isEmpty == (id == "06E410"))
    }
    for id in ["061812","061412","062812","062410","064810","065C10","066010","067010",
               "050C14","061014","062414","062C14","064414","065014","065414","065854"] {
        #expect(catalog.model(id:id)?.supportsGame == true)
    }
    #expect(catalog.model(id:"064412")?.supportsGame == false)
    #expect(catalog.model(id:"060C12")?.features.contains(FeatureDefinition("wear",4)) == true)
    #expect(catalog.model(id:"065414")?.features.contains(FeatureDefinition("wind",26)) == true)
    #expect(catalog.model(id:"062410")?.function["findDevice"].enabled == true)
    #expect(catalog.model(id:"06EC10")?.function["findDevice"].enabled == true)
    #expect(catalog.model(id:"065052")?.function["findDevice"].enabled == false)
}

@Test func revisedNoiseCodebooksAndInvalidMasks() throws {
    let catalog=try ModelCatalog()
    for model in catalog.models.filter(\.realmeNoise) {
        for option in model.noiseOptions {
            var state=DeviceState()
            state.apply(OPOFrame(command:0x810C,payload:[0]+option.payload),model:model)
            #expect(state.noise == option.mode)
            state.apply(OPOFrame(command:0x0204,payload:[3]+option.payload+[0]),model:model)
            #expect(state.noise == option.mode)
        }
        for malformed:[UInt8] in [[0,1,1],[0,1,1,3],[0,2,1,8],[0,1,2,1],[0,1,1,8,1],[0,1,1,0]] {
            var state=DeviceState()
            state.apply(OPOFrame(command:0x810C,payload:malformed),model:model)
            #expect(state.noise == nil && !state.observedQueries.contains(Command.noise))
        }
    }
    for (id,mode) in [("062412",NoiseMode.anc),("064C12",.deep),("067814",.off),("06EC10",.off)] {
        var state=DeviceState()
        state.apply(OPOFrame(command:0x810C,payload:[0,1,1,8,0]),model:catalog.model(id:id))
        #expect(state.noise == mode)
    }
    #expect(catalog.model(id:"063C12")?.noiseOptions.contains { $0.mode == .smart } == false)
    var t200=DeviceState()
    t200.apply(OPOFrame(command:0x8103,payload:[0,0x52,0x54,6,4,0,2]))
    #expect(t200.productID == "065452")
}

@Test func realmeHeaderIsOptInAndStillRequiresWholeRecord() throws {
    var bytes=try OPOFrameCodec.encode(OPOFrame(command:0x8106,payload:[0,1,1,12]))
    bytes[2]=4
    var decoder=OPOFrameCodec()
    #expect(decoder.feed(bytes).isEmpty)
    decoder.acceptsRealmeHeader=true
    #expect(decoder.feed(bytes).first?.payload == [0,1,1,12])
    bytes[2]=1
    #expect(decoder.feed(bytes).isEmpty)
    bytes[2]=4
    bytes[7]=3
    #expect(decoder.feed(bytes).isEmpty)
}
