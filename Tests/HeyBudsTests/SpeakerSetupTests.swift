// SPDX-License-Identifier: GPL-3.0-or-later
@testable import HeyBudsKit
import Foundation
import HeyBudsBluetooth
import Testing

@MainActor struct SpeakerSetupTests {
    @Test func speakerNamesMustBeUniqueBeforeSelection() {
        let names = ["EDIFIER M60", "  edifier   m60 ", "EDIFIER M90", "Lumina", "Ｌｕｍｉｎａ"]
        #expect(!SpeakerCheck.uniqueName("EDIFIER M60", among: names))
        #expect(!SpeakerCheck.uniqueName("Lumina", among: names))
        #expect(!SpeakerCheck.uniqueName("Other", among: names))
        #expect(!SpeakerCheck.uniqueName(" ", among: [" "]))
        #expect(SpeakerCheck.uniqueName("EDIFIER M90", among: names))
    }

    @Test func defaultOutputMustHaveAUniqueRouteAndName() {
        let selected = BluetoothAudioRoute(uid: "selected", objectID: 12)
        func output(_ name: String, route: BluetoothAudioRoute) -> DeviceCandidate {
            DeviceCandidate(id: route.uid, name: name, audioConnected: true,
                            classicAddress: nil, systemAudioOnly: true, audioRoute: route)
        }
        let first = output("Speaker", route: selected)
        let duplicate = output("speaker", route: .init(uid: "another", objectID: 13))
        let reused = output("Other", route: .init(uid: "replacement", objectID: 12))
        #expect(SpeakerCheck.audioChoice([first], defaultID: 12) == .selected(selected, "Speaker"))
        #expect(SpeakerCheck.audioChoice([first], defaultID: nil) == .missing)
        #expect(SpeakerCheck.audioChoice([first], defaultID: 13) == .missing)
        #expect(SpeakerCheck.audioChoice([first, duplicate], defaultID: 12) == .ambiguous)
        #expect(SpeakerCheck.audioChoice([first, reused], defaultID: 12) == .ambiguous)
    }

    @Test func stopBeforeTrialDoesNotWrite() async {
        let result = await SpeakerCheck.run(stopping: { true }, read: { .volume(0.5) }) { _, _ in
            Issue.record("No change after a stop request")
            return .blocked
        }
        #expect(result == "stopped")
    }

    @Test func stopDuringTrialStillRestoresAndKeepsPass() async {
        var stopping = false
        var sent = [SpeakerValue]()
        let result = await SpeakerCheck.run(stopping: { stopping }, read: { .volume(0.5) }) { value, restoring in
            sent.append(value)
            if !restoring { stopping = true }
            return .sent(value)
        }
        #expect(sent == [.volume(0.4375), .volume(0.5)])
        #expect(result == "passed")
    }

    @Test func staleReplyOrMissingRestorationIsNotSuccess() async {
        for reply in [SpeakerValue.source(.bluetooth), nil] {
            var count = 0
            let result = await SpeakerCheck.run(stopping: { false }, read: { .source(.bluetooth) }) { _, restoring in
                count += 1
                return .sent(restoring ? .source(.bluetooth) : reply)
            }
            #expect(result == "failed")
            #expect(count == 2)
        }
        let lost = await SpeakerCheck.run(stopping: { false }, read: { .source(.bluetooth) }) { value, restoring in
            .sent(restoring ? nil : value)
        }
        #expect(lost == "restoreFailed")
    }

    @Test func blockedTrialNeverTriggersRestore() async {
        for reason in ["route", "uid", "volume", "permission", "stop", "readOnly"] {
            var writes = [Float]()
            var stopped = false
            let route = BluetoothAudioRoute(uid: "selected", objectID: 12)
            let result = await SpeakerCheck.run(stopping: { stopped }, read: { .volume(0.5) }) { target, restoring in
                if restoring { Issue.record("Blocked trial tried to restore \(reason)") }
                guard case let .volume(value) = target else { return .blocked }
                let sent = SpeakerCheck.sendVolume(value, to: route, restoring: restoring, mayStart: {
                    stopped = reason == "stop"
                    return !stopped && reason != "permission"
                }, resolve: { _ in
                    .init(uid: reason == "uid" ? "reused" : "selected",
                          level: .init(value: reason == "volume" ? 0.2 : 0.5, writable: reason != "readOnly"),
                          write: { writes.append($0) })
                }, defaultID: { reason == "route" ? 99 : 12 })
                return sent ? .sent(target) : .blocked
            }
            #expect(writes.isEmpty)
            #expect(result == (reason == "stop" ? "stopped" : "failed"))
        }
    }

    @Test func restorationNeverTargetsReplacementOutput() {
        let route = BluetoothAudioRoute(uid: "selected", objectID: 12)
        var writes = [Float]()
        for uid in ["selected", "replacement"] {
            let sent = SpeakerCheck.sendVolume(0.5, to: route, restoring: true, mayStart: { false }, resolve: { id in
                #expect(id == 12)
                return .init(uid: uid, level: .init(value: 0.4375, writable: true), write: { writes.append($0) })
            }, defaultID: { 99 })
            #expect(sent == (uid == "selected"))
        }
        #expect(writes == [0.5])
    }

    @Test func blockedBLEWriteAndUnsentRestoration() async {
        var calls = 0
        let blocked = await SpeakerCheck.run(stopping: { false }, read: { .source(.analog) }) { _, _ in
            calls += 1
            return .blocked
        }
        #expect(calls == 1)
        #expect(blocked == "failed")
        let lost = await SpeakerCheck.run(stopping: { false }, read: { .source(.analog) }) { target, restoring in
            restoring ? .blocked : .sent(target)
        }
        #expect(lost == "restoreFailed")
    }

    @Test func doNotGuessColorOrIncreaseQuietOutput() {
        #expect(SpeakerValue.volume(0.09).trial == nil)
        #expect(SpeakerValue.volume(.nan).trial == nil)
        #expect(SpeakerValue.lighting(.solid, Data([1,2,3,0,0,0])).trial == nil)
        #expect(SpeakerValue.lighting(.off, Data([1,2,3,0,0,0])).trial == nil)
        let known = SpeakerValue.lighting(.solid, Data([0,170,255,0,0,0]))
        #expect(known.trial != nil)
        #expect(!known.matches(.lighting(.solid, Data(repeating: 0, count: 6)), restoring: true))
    }

    @Test func edifierRequiresServiceGroupAndFreshRead() {
        #expect(EdifierProfile.identify(services: [EdifierProfile.m60.service, EdifierProfile.m90.service]) == nil)
        var session = EdifierSession(profile: .m90)
        #expect(session.read(.input) != nil)
        #expect(session.receive(Data([0xbb,0xec,0x61,0,2,0x0f,1,0x1a])) == nil)
        let baseline = Data([0xbb,0xec,0x61,0,2,0x1d,1,0x28])
        #expect(session.receive(baseline) == .read)
        #expect(session.read(.backlight) == nil)
        #expect(session.change(.input(2)) != nil)
        #expect(session.receive(baseline) == nil)
        #expect(session.read(.input) != nil)
        #expect(session.receive(baseline) == .mismatch)
        #expect(session.change(.input(1), restoring: true) != nil)
        #expect(session.read(.input) != nil)
        #expect(session.receive(baseline) == .confirmed)
    }

    @Test func luminaRequiresFirmwareAndFullRead() {
        var fields: [LuminaField: Data] = [.maker: Data("Klipsch Group, Inc.".utf8), .model: Data("1073451".utf8),
            .firmware: Data("1.0.2".utf8), .input: Data([0]), .mode: Data([6]), .color: Data(repeating: 0, count: 6)]
        #expect(LuminaSnapshot(fields) == nil)
        fields[.firmware] = Data("1.0.1".utf8)
        var exchange = LuminaExchange()
        #expect(exchange.start(.input(.analog)) == false)
        for key in LuminaField.allCases { #expect(exchange.advance(.read(key), data: fields[key]) == true) }
        #expect(exchange.start(.input(.analog)) == true)
        #expect(exchange.advance(.write(.input, Data([1]))) == true)
        #expect(exchange.matches == nil)
        #expect(exchange.advance(.settle) == true)
        for key in LuminaField.controls { #expect(exchange.advance(.read(key), data: fields[key]) == true) }
        #expect(exchange.matches == false)
    }

    @Test func damagedHistoryIsNeverOverwrittenAndValidRowsRemainVisible() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = SpeakerRecord(model: .m90, results: ["connection":"passed", "input":"skipped"],
                                 checked: Date(timeIntervalSinceReferenceDate: 42))
        try item.save(in: directory)
        let file = directory.appendingPathComponent("speaker-v1.json")
        let valid = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        let unknown = #"{"model":"Future Speaker","results":{"connection":"passed"},"checked":12}"#
        let invalid = #"{"model":"EDIFIER M90","results":{"connection":"passed","lighting":"failed"},"checked":10}"#
        let extended = #"{"model":"EDIFIER M90","results":{"connection":"passed"},"checked":17,"newField":true}"#
        for badRow in [unknown, invalid, extended, "null"] {
            let bytes = Data("[\(badRow),\(valid)]".utf8)
            try bytes.write(to: file)
            #expect(SpeakerRecord.history(in: directory).contains(item))
            #expect(throws: (any Error).self) { try item.save(in: directory) }
            #expect(try Data(contentsOf: file) == bytes)
        }
        for bytes in [Data("[".utf8), Data("{}".utf8), Data(repeating: 32, count: 65536)] {
            try bytes.write(to: file)
            #expect(SpeakerRecord.history(in: directory).isEmpty)
            #expect(throws: (any Error).self) { try item.save(in: directory) }
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    @Test func legacyHistoryKeepsTwentyMostRecentRecords() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for time in 0...21 {
            try SpeakerRecord(model: .audio, results: ["connection":"stopped"],
                              checked: Date(timeIntervalSinceReferenceDate: Double(time))).save(in: directory)
        }
        let history = SpeakerRecord.history(in: directory)
        #expect(history.map(\.checked.timeIntervalSinceReferenceDate) == (2...21).reversed().map(Double.init))
    }

    @Test func historyOnlyContainsValidatedResults() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = SpeakerRecord(model: .m60, results: ["connection":"passed", "lighting":"passed", "input":"skipped"], checked: Date())
        try item.save(in: directory)
        #expect(SpeakerRecord.history(in: directory).first?.results == item.results)
        #expect(!SpeakerRecord(model: .m90, results: item.results, checked: Date()).valid)
        #expect(!SpeakerRecord(model: .audio, results: ["connection":"passed", "name":"private"], checked: Date()).valid)
    }
}
