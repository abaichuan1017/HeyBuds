import Foundation
import Testing
@testable import HeySpeaker

struct EdifierTests {
    private let m60Bluetooth = Data([0xbb, 0xec, 0x61, 0, 2, 0x0f, 1, 0x1a])
    private let m90Bluetooth = Data([0xbb, 0xec, 0x61, 0, 2, 0x1d, 1, 0x28])
    private let m60Normal = Data([0xbb, 0xec, 0x84, 0, 3, 3, 1, 1, 0x33])

    @Test func requireUniqueService() {
        let m60 = "4809f601-1a48-11e9-ab14-d663bd873d93"
        let m90 = "48094503-1a48-11e9-ab14-d663bd873d93"
        #expect(EdifierProfile.identify(services: [m60]) == .m60)
        #expect(EdifierProfile.identify(services: [m90]) == .m90)
        #expect(EdifierProfile.identify(services: [m60, m90]) == nil)
        #expect(EdifierProfile.identify(services: [m90, m90]) == nil)
        #expect(EdifierProfile.identify(services: ["EDIFIER M60", "F600", "4503"]) == nil)
    }

    @Test func ignoreForeignGroupAndCorruptData() {
        var session = EdifierSession(profile: .m60)
        #expect(session.change(.input(2)) == nil)
        #expect(session.read(.backlight) == nil)
        #expect(session.read(.input) == Data([0xaa, 0xec, 0x61, 0, 0, 0xf7]))
        #expect(session.receive(m90Bluetooth) == nil)
        #expect(session.receive(m60Normal) == nil)
        for n in 0..<m60Bluetooth.count {
            #expect(session.receive(m60Bluetooth.prefix(n)) == nil)
            var corrupt = m60Bluetooth
            corrupt[n] ^= 1
            #expect(session.receive(corrupt) == nil)
        }
        #expect(session.receive(Data([0xbb, 0xec, 0x61, 0, 2, 15, 4, 0x1d])) == nil)
        #expect(session.input == nil)
        #expect(session.change(.input(3)) == nil)
        #expect(session.receive(m60Bluetooth) == .read)
        #expect(session.input == 1)
    }

    @Test func checkAllEightInputFrames() {
        for profile in EdifierProfile.allCases {
            let group: UInt8 = profile == .m60 ? 0x0f : 0x1d
            let count = profile == .m60 ? 3 : 5
            let firstWrite: UInt8 = profile == .m60 ? 0x0a : 0x18
            let firstRead: UInt8 = profile == .m60 ? 0x1a : 0x28
            #expect(profile.inputs.count == count)
            #expect(profile.inputs.last == "AUX")
            for i in UInt8(0)..<UInt8(count) {
                var session = EdifierSession(profile: profile)
                _ = session.read(.input)
                let start: UInt8 = i == 0 ? 2 : 1
                let initial = Data([0xbb, 0xec, 0x61, 0, 2, group, start, firstRead + start - 1])
                let reply = Data([0xbb, 0xec, 0x61, 0, 2, group, i + 1, firstRead + i])
                let ack = Data([0xbb, 0xec, 0x62, 0, 1, 1, 0x0b])
                #expect(session.receive(initial) == .read)
                #expect(session.change(.input(start)) == nil)
                #expect(session.change(.input(0)) == nil)
                #expect(session.change(.input(UInt8(count + 1))) == nil)
                #expect(session.change(.input(i+1)) == Data([0xaa, 0xec, 0x62, 0, 2, group, i + 1, firstWrite + i]))
                #expect(session.receive(ack) == nil)
                #expect(session.receive(reply) == nil)
                #expect(session.input == start)
                #expect(session.busy)
                #expect(session.read(.backlight) == nil)
                #expect(session.read(.input) != nil)
                #expect(session.receive(ack) == nil)
                #expect(session.receive(reply) == .confirmed)
                #expect(session.input == i + 1)
                #expect(!session.busy)
            }
        }
    }

    @Test func m90BlocksLightAndReportsMismatchedInput() {
        var session = EdifierSession(profile: .m90)
        _ = session.read(.input)
        #expect(session.receive(m90Bluetooth) == .read)
        #expect(session.read(.backlight) == nil)
        #expect(session.receive(m60Normal) == nil)
        #expect(session.change(.backlight(.init(timer: 2, sensitivity: 1))) == nil)
        #expect(session.change(.input(5)) != nil)
        _ = session.read(.input)
        #expect(session.receive(m90Bluetooth) == .mismatch)
        #expect(session.input == 1)
    }

    @Test func backlightRequiresConfirmedFieldsAndIndependentReadback() {
        var session = EdifierSession(profile: .m60)
        _ = session.read(.input)
        _ = session.receive(m60Bluetooth)
        let target = EdifierBacklight(timer: 1, sensitivity: 1)
        #expect(session.change(.backlight(target)) == nil)
        #expect(session.read(.backlight) == Data([0xaa, 0xec, 0x84, 0, 0, 0x1a]))
        #expect(session.receive(Data([0xbb, 0xec, 0x84, 0, 3, 2, 2, 1, 0x33])) == nil)
        #expect(session.receive(Data([0xbb, 0xec, 0x84, 0, 3, 3, 4, 1, 0x36])) == nil)
        #expect(session.receive(Data([0xbb, 0xec, 0x84, 0, 3, 3, 1, 3, 0x35])) == nil)
        #expect(session.receive(Data([0xbb, 0xec, 0x84, 0, 3, 3, 1, 0, 0x32])) == .read)
        #expect(session.change(.backlight(.init(timer: 4, sensitivity: 0))) == nil)
        #expect(session.change(.backlight(.init(timer: 0, sensitivity: 3))) == nil)
        #expect(session.change(.backlight(target)) == Data([0xaa, 0xec, 0x85, 0, 3, 3, 1, 1, 0x23]))
        #expect(session.change(.input(2)) == nil)
        _ = session.read(.backlight)
        #expect(session.receive(Data([0xbb, 0xec, 0x85, 0, 3, 3, 1, 1, 0x34])) == nil)
        #expect(session.receive(m60Normal) == .confirmed)
        #expect(session.light == target)
        _ = session.read(.backlight)
        session.omitUnavailableLight()
        #expect(session.light == nil)
        #expect(session.change(.input(2)) != nil)
    }

    @MainActor @Test func previewDoesNotStartScanning() {
        let real = EdifierModel()
        #expect(!real.active)
        #expect(real.candidates.isEmpty)
        let preview = EdifierModel(demo: true)
        #expect(preview.session?.input == 2)
        #expect(preview.session?.light == EdifierBacklight(timer: 1, sensitivity: 1))
        preview.close()
        preview.scan()
        #expect(preview.session == nil)
        #expect(!preview.active)
    }
}
