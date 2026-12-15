// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsProtocol

@Test func systemBatteryProfileAllowsOnlyReviewedFields() throws {
    let good = try SystemBatteryProfile(data: Data(#"{"model":"Example Buds 3","battery":["left","right","case"]}"#.utf8))
    #expect(good.model == "Example Buds 3")
    #expect(good.battery == [.left, .right, .enclosure])
    for sample in [
        #"{"model":"Example Buds 3","battery":["left","left"]}"#,
        #"{"model":"Example Buds 3","battery":["case"]}"#,
        #"{"model":"Example Buds 3","battery":["main","left"]}"#,
        #"{"model":"Example Buds 3","battery":["unknown"]}"#,
        #"{"model":"Example Buds 3","battery":[]}"#,
        #"{"model":"Example Buds 3","battery":["main"],"control":"oppo"}"#,
        #"{"model":"1234567890AB","battery":["main"]}"#,
        #"{"model":"Example.local","battery":["main"]}"#,
        #"{"model":"My\nHeadphones","battery":["main"]}"#
    ] {
        #expect(throws: (any Error).self) { try SystemBatteryProfile(data: Data(sample.utf8)) }
    }
}

@Test func systemBatteryProfilesLoadByExactNameWithoutChangingProtocolRouting() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = Data(#"{"model":"Example Buds 3","battery":["main"]}"#.utf8)
    try data.write(to: folder.appendingPathComponent("SystemBattery-example.json"))
    try data.write(to: folder.appendingPathComponent("Unrelated.json"))
    let profiles = try SystemBatteryProfile.load(from: #require(Bundle(url: folder)))
    #expect(profiles.keys.sorted() == ["example buds 3"])
    #expect(profiles["example buds 3"]?.battery == [.main])
    #expect(profiles["example buds 3 pro"] == nil)
    let catalog = try ModelCatalog()
    #expect(catalog.routingFamily(name: "Example Buds 3", services: []) == nil)
    #expect(catalog.routingFamily(name: "Example Buds 3", services: [.oppo]) == .oppo)
}
