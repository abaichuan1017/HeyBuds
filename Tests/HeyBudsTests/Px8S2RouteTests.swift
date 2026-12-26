import Foundation
import Testing
import HeyBudsBluetooth
@testable import HeyBudsKit

@Test func px8S2RequiresOneLiveIdentifiedAudioRoute() {
    let route = BluetoothAudioRoute(uid:"synthetic",objectID:1)
    let device = DeviceCandidate(id:"fixture",name:"Px8 S2",audioConnected:true,
                                 classicAddress:Array(repeating:"12",count:6).joined(separator:"-"),family:.bowersWilkins,audioRoute:route)
    let output = SystemAudio.Output(route:route,name:"Px8 S2",address:String(repeating:"12", count:6))
    #expect(SystemAudio.matchesPx8S2(device,outputs:[output]))
    #expect(!SystemAudio.matchesPx8S2(device,outputs:[]))
    #expect(!SystemAudio.matchesPx8S2(device,outputs:[output,output]))
    #expect(!SystemAudio.matchesPx8S2(device,outputs:[.init(route:route,name:"Px8",address:output.address)]))
    #expect(!SystemAudio.matchesPx8S2(device,outputs:[.init(route:route,name:"Px8 S2",address:nil)]))
}
