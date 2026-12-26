@testable import HeyBudsKit
import Testing
import HeyBudsProtocol
@testable import HeyBuds

@Test func bassPreviewsDuringDragAndRevertsToReadbackAfterOneWrite() {
    var edit=BassAdjustment()
    edit.tracking=true
    for value:UInt8 in [2,4,5,6] {
        edit.preview=value
        #expect(edit.preview == value)
        #expect(edit.released == nil)
    }
    edit.tracking=false
    #expect(edit.released == 6)
    let request=edit.request(current:2,writable:true)
    #expect(request == 6 && edit.preview == 6)
    #expect(edit.released == nil)
    let duplicate=edit.request(current:2,writable:true)
    #expect(duplicate == nil)
    // A rejected write leaves the device's current value unchanged.
    edit.finish()
    #expect(edit.preview == nil && edit.released == nil)
}

@Test func bassKeyboardChangesNeedNoDragAndUnchangedValuesDoNotWrite() {
    var edit=BassAdjustment()
    edit.preview=5
    let unchanged=edit.request(current:5,writable:true)
    #expect(unchanged == nil && edit.preview == nil)
    edit.preview=6
    let busy=edit.request(current:5,writable:false)
    #expect(busy == nil && edit.preview == nil)
    edit.preview=4
    let adjusted=edit.request(current:5,writable:true)
    #expect(adjusted == 4)
    edit.finish()
    #expect(edit.preview == nil)
}

@Test func equalizerNameLimitMatchesUTF8ReadbackAndFrameBudget() throws {
    var entry=CustomEQEntry(name:String(repeating:"音",count:8),frequencies:XiaomiProtocol.frequencies,
                            gains:Array(repeating:0,count:10))
    #expect(EQEditingContext.supportsNaming(.huawei))
    #expect(EQEditingContext.validName(entry,family:.huawei))
    entry.name += "1"
    #expect(!EQEditingContext.validName(entry,family:.huawei))
    #expect(EQEditingContext.supportsNaming(.oppo))
    entry.name="Rock!"
    #expect(!EQEditingContext.validName(entry,family:.oppo))
    entry.name=""
    #expect(!EQEditingContext.validName(entry,family:.huawei))

    for bands in [6,10,64] {
        let limit=try #require(EQEditingContext.nameByteLimit(.oppo,bands:bands))
        entry.frequencies=Array(repeating:100,count:bands)
        entry.gains=Array(repeating:0,count:bands)
        entry.name=String(repeating:"a",count:limit)
        #expect(EQEditingContext.validName(entry,family:.oppo))
        _ = try FeatureCodec.customPayload(entry)
        entry.name += "a"
        #expect(!EQEditingContext.validName(entry,family:.oppo))
        #expect(throws:ProtocolError.invalidPayload) { try FeatureCodec.customPayload(entry) }
    }
}

@Test func equalizerFixedSlotsKeepDeviceNamesWithoutApplyingTextFieldValidation() {
    let entry=CustomEQEntry(id:254,name:"My EQ",frequencies:[100],gains:[1])
    for family:EarbudFamily in [.soundcore,.sennheiser,.xiaomi] {
        #expect(!EQEditingContext.supportsNaming(family))
        #expect(EQEditingContext.nameByteLimit(family,bands:1) == nil)
        #expect(EQEditingContext.validName(entry,family:family))
        #expect(EQEditingContext.displayName(entry,family:family) == "My EQ")
    }
    #expect(!EQEditingContext.supportsNaming(nil))
}
