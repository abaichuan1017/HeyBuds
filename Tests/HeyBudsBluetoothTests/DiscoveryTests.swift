import Testing
import HeyBudsProtocol
@testable import HeyBudsBluetooth

/// The three-state identity check that decides the automatic device list.
/// Values are the ones macOS reports for real hardware; the iPhone case guards
/// against reading the Audio service bit instead of the major device class.
@Test func discoveryAdmissionUsesClassOfDeviceThenAudioSink() {
    // Audio/Video major class is enough, even when the SDP cache is empty.
    for cod:UInt32 in [0x240400,0x240404,0x240418,0x240410] {
        #expect(Discovery.visibility(classOfDevice:cod,hasAudioSink:false) == .automatic, "0x\(String(cod,radix:16))")
        #expect(Discovery.visibility(classOfDevice:cod,hasAudioSink:true) == .automatic, "0x\(String(cod,radix:16))")
    }
    // A known non-audio class is never rescued by an audio sink record.
    let nonAudio:[(UInt32,String)] = [
        (0x000580,"mouse"),(0x000540,"keyboard"),(0x5A020C,"Android phone"),
        (0x7A020C,"iPhone: audio service bit is set, major class is still Phone"),
        (0x01010C,"laptop"),(0x000704,"watch"),(0x000300,"LAN"),(0x000680,"printer"),
    ]
    for (cod,label) in nonAudio {
        #expect(Discovery.visibility(classOfDevice:cod,hasAudioSink:true) == .nonAudio, "0x\(String(cod,radix:16)) \(label)")
    }
    // Unknown and uncategorized classes fall back to the audio sink evidence.
    for cod:UInt32 in [0x000000,0x001F00] {
        #expect(Discovery.visibility(classOfDevice:cod,hasAudioSink:true) == .automatic, "0x\(String(cod,radix:16)) with sink")
        #expect(Discovery.visibility(classOfDevice:cod,hasAudioSink:false) == .unknown, "0x\(String(cod,radix:16)) without sink")
    }
}

/// A speaker with no control protocol still needs a candidate: the identity
/// filter decides which paired devices are listed, it does not replace the
/// system-audio path that shows connection and disconnection tips.
@Test func systemAudioCandidatesSurviveTheIdentityFilter() throws {
    let catalog=try ModelCatalog()
    func candidate(isAudio:Bool, includingSystemAudio:Bool) -> DeviceCandidate? {
        Discovery.candidate(name:"Kitchen speaker",address:"fixture",connected:true,catalog:catalog,
                            advertised:[:],samsungID:.absent,isAudio:isAudio,includingSystemAudio:includingSystemAudio)
    }
    let speaker=try #require(candidate(isAudio:true,includingSystemAudio:true))
    #expect(speaker.systemAudioOnly)
    #expect(speaker.family == nil)
    // The system-audio path is opt-in, so a caller asking for controls only still
    // gets nothing for a device it cannot drive.
    #expect(candidate(isAudio:true,includingSystemAudio:false) == nil)
    #expect(candidate(isAudio:false,includingSystemAudio:true) == nil)
}

@Test func noiseFeedbackRetainsOnlySpecificServiceFamiliesWithoutGrantingControl() throws {
    let catalog = try ModelCatalog()
    let generic = try #require(Discovery.candidate(name:"Example", address:"fixture", connected:true, catalog:catalog,
        advertised:[.huawei:["SPP"]], samsungID:.absent, isAudio:true, includingSystemAudio:true))
    #expect(generic.advertisedControlFamilies.isEmpty && generic.systemAudioOnly)
    let ambiguous = try #require(Discovery.candidate(name:"Example", address:"fixture", connected:true, catalog:catalog,
        advertised:[.samsung:[SamsungProfile.service], .huawei:["SPP"]], samsungID:.unknown, isAudio:true, includingSystemAudio:true))
    #expect(ambiguous.advertisedControlFamilies == [.samsung])
    #expect(ambiguous.systemAudioOnly && ambiguous.family == nil && ambiguous.controlServiceUUID == nil)
}

@Test func unknownClassRequiresAnAudioRouteButKnownNonAudioStaysManual() {
    var candidate=DeviceCandidate(id:"fixture",name:"Device",audioConnected:true,classicAddress:"fixture",
                                  systemAudioOnly:true,visibility:.unknown)
    #expect(!candidate.automaticallyVisible)
    candidate.audioRoute=BluetoothAudioRoute(uid:"fixture",objectID:42)
    #expect(candidate.automaticallyVisible)
    candidate.visibility = .nonAudio
    #expect(!candidate.automaticallyVisible)
    candidate.visibility = .unknown
    candidate.audioRoute=nil
    #expect(!candidate.automaticallyVisible)
    candidate.visibility = .automatic
    candidate.audioConnected=false
    #expect(candidate.automaticallyVisible)
}

@Test func knownClassesSkipAudioProfileLookups() {
    var calls=0
    func lookup() -> Bool { calls += 1; return false }
    _=Discovery.visibility(classOfDevice:0x240404,hasAudioSink:lookup())
    _=Discovery.visibility(classOfDevice:0x000580,hasAudioSink:lookup())
    #expect(calls == 0)
    _=Discovery.visibility(classOfDevice:0,hasAudioSink:lookup())
    #expect(calls == 1)
}

@Test func manualSelectionPreservesDeviceIdentityAndControlLimits() throws {
    let catalog=try ModelCatalog()
    var renamed=try #require(Discovery.candidate(name:"Commute",address:"fixture",connected:false,catalog:catalog,
        advertised:[.samsung:[SamsungProfile.service]],samsungID:.model(.buds4Pro),isAudio:true,includingSystemAudio:true))
    renamed.visibility=Discovery.visibility(classOfDevice:0x000580,hasAudioSink:false)
    #expect(!renamed.automaticallyVisible)
    #expect(renamed.model(in:catalog)?.id == SamsungProfile.buds4Pro.modelID)
    #expect(renamed.controlServiceUUID == SamsungProfile.service)

    var generic=try #require(Discovery.candidate(name:"OPPO Phone",address:"fixture",connected:true,catalog:catalog,
        advertised:[:],samsungID:.absent,isAudio:true,includingSystemAudio:true))
    generic.visibility=Discovery.visibility(classOfDevice:0x5A020C,hasAudioSink:true)
    #expect(!generic.automaticallyVisible)
    #expect(generic.systemAudioOnly && generic.family == nil && generic.controlServiceUUID == nil)
}

@Test func unlistedAdaptationRoutesComeFromDedicatedServicesNotNicknamesOrSerialPorts() throws {
    let catalog = try ModelCatalog()
    func candidate(_ records: [EarbudFamily: [String]], fastPair: Bool = false,
                   name: String = "New headphones", products: Set<BluetoothProductID> = []) throws -> DeviceCandidate {
        try #require(Discovery.candidate(name: name, address: "test", connected: true, catalog: catalog,
            advertised: records, samsungID: .absent, isAudio: true, includingSystemAudio: true,
            productIDs: products, hasFastPairService: fastPair))
    }
    #expect(try candidate([:], name: "OPPO Custom").localServices.isEmpty)
    #expect(try candidate([.huawei: [EarbudFamily.huawei.serviceUUID!]]).localServices.isEmpty)
    #expect(try candidate([.oppo: [GoogleMaestro.service]]).localServices.isEmpty)
    #expect(try candidate([.oppo: [LocalService.opo.uuid], .vivo: [LocalService.gaia.uuid]]).localServices.isEmpty)
    #expect(try candidate([.oppo: [LocalService.opo.uuid]], products: [.init(source: 2, vendor: 0x054C, product: 9)]).localServices.isEmpty)
    for route in LocalService.allCases where !route.isBLE {
        if let family = route.family {
            let device = try candidate([family: [route.uuid]], fastPair: true)
            #expect(device.localServices == [route, .fastPair])
            if route == .maestro { #expect(device.systemAudioOnly && device.family == nil) }
        }
    }
    #expect(try candidate([:], fastPair: true).localServices == [.fastPair])
}

@Test func opoUsesTheModelSpecificAdvertisedServiceAndNeverLearnsOnPlainSPP() throws {
    let catalog = try ModelCatalog()
    let alt = EarbudFamily.opoAlternate, original = LocalService.opo.uuid
    func candidate(_ name: String, _ records: [EarbudFamily: [String]], spp: Bool = false) throws -> DeviceCandidate {
        try #require(Discovery.candidate(name: name, address: "fixture", connected: true, catalog: catalog,
            advertised: records, samsungID: .absent, isAudio: true, includingSystemAudio: true, uniqueAirProSPP: spp))
    }
    let unknown = try candidate("Renamed earbuds", [.oppo: [alt]])
    #expect(unknown.family == .oppo && unknown.controlServiceUUID == alt)
    #expect(unknown.localServices == [.opoAlternate])
    let privateServices: [EarbudFamily: [String]] = [.oppo: [original, alt]]
    #expect(try candidate("OnePlus Buds Z2", privateServices).controlServiceUUID == alt)
    #expect(try candidate("OPPO Enco X4", privateServices).controlServiceUUID == original)
    #expect(try candidate("realme Buds Air Pro", privateServices, spp: true).controlServiceUUID == original)
    let spp = try candidate("realme Buds Air Pro", [:], spp: true)
    #expect(spp.controlServiceUUID == EarbudFamily.standardSPP && spp.localServices.isEmpty)
    #expect(try candidate("realme Buds Air Pro", [:]).controlServiceUUID == nil)
    #expect(try candidate("realme Buds Air Pro 2", [:], spp: true).controlServiceUUID == nil)
    #expect(try candidate("renamed", [:], spp: true).family == nil)
    let ambiguous = try candidate("OnePlus Buds Z2", [.oppo: [alt], .vivo: [LocalService.gaia.uuid]])
    #expect(ambiguous.systemAudioOnly && ambiguous.localServices.isEmpty)
}
