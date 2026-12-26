import CoreBluetooth
import Foundation
import Testing
@testable import HeySpeaker

struct LuminaTests {
    private static let sample: [LuminaField: Data] = [
        .maker: Data("Klipsch Group, Inc.".utf8), .model: Data("1073451".utf8),
        .firmware: Data("1.0.1".utf8), .input: Data([2]),
        .mode: Data([5]), .color: Data([255, 0, 0, 255, 0, 127])
    ]

    private func read(_ values: [LuminaField: Data]) -> LuminaExchange {
        var session = LuminaExchange()
        for field in LuminaField.allCases {
            guard session.advance(.read(field), data: values[field]) else { break }
        }
        return session
    }

    @Test func addressesAndCapabilities() {
        let suffix = "-0D18-442C-BABE-F85B5BAA6F11"
        #expect(LuminaField.input.service.uuidString == "DA6D0FD1" + suffix)
        #expect(LuminaField.input.uuid.uuidString == "DA6D0FD2" + suffix)
        #expect(LuminaField.mode.service.uuidString == "DA6D0FE1" + suffix)
        #expect(LuminaField.color.service == LuminaField.mode.service)
        #expect(LuminaField.mode.uuid.uuidString == "DA6D0FF2" + suffix)
        #expect(LuminaField.color.uuid.uuidString == "DA6D0FF3" + suffix)
        #expect(LuminaField.model.service.uuidString == "180A")
        #expect(LuminaField.model.accepts(.read))
        for field in LuminaField.controls {
            #expect(field.accepts([.read, .write, .notify]))
            #expect(!field.accepts([.read, .writeWithoutResponse]))
            #expect(!field.accepts(.write))
        }
    }

    @Test func noWriteUnlessIdentified() {
        var blank = LuminaExchange()
        let request = LuminaAction.input(.pc)
        let allowed = blank.start(request)
        #expect(!allowed)
        for field in LuminaField.allCases {
            var fixture = Self.sample
            fixture[field] = nil
            var session = read(fixture)
            let partial = session.start(request)
            #expect(!partial)
            fixture[field] = Data([255])
            session = read(fixture)
            let malformed = session.start(request)
            #expect(!malformed)
        }
        var newer = Self.sample
        newer[.firmware] = Data("1.0.2".utf8)
        var untested = read(newer)
        let attempted = untested.start(request)
        #expect(!attempted)
    }

    @Test func inputReadback() {
        for (byte, source) in [LuminaInput.bluetooth, .analog, .pc, .usb].enumerated() {
            var session = read(Self.sample)
            #expect(session.snapshot?.input == .pc)
            session.start(.input(source))
            #expect(session.next == .write(.input, Data([UInt8(byte)])))
            let other = session.advance(.write(.mode, Data([1])))
            #expect(!other)
            let acknowledged = session.advance(.write(.input, Data([UInt8(byte)])))
            #expect(acknowledged)
            #expect(session.matches == nil)
            #expect(session.snapshot == nil)
            let reentrant = session.start(.light(.off, .white))
            #expect(!reentrant)
            let waited = session.advance(.settle)
            #expect(waited)
            for field in LuminaField.controls {
                let accepted = session.advance(.read(field), data: Self.sample[field])
                #expect(accepted)
            }
            #expect(session.matches == (source == .pc))
            #expect(session.snapshot?.input == .pc)
        }
    }

    @Test func modeBeforeColor() {
        for (value, mode) in [LuminaMode.rainbow, .breathe, .solid, .aurora, .music, .off].enumerated() {
            var session = read(Self.sample)
            session.start(.light(mode, .flame))
            let apply = session.advance(.write(.mode, Data([UInt8(value + 1)])))
            #expect(apply)
            let expected: [UInt8]? = switch mode {
            case .solid, .breathe: [255, 127, 0, 0, 0, 0]
            case .music: [0, 255, 255, 0, 0, 255]
            case .aurora: [0, 0, 255, 0, 255, 255]
            default: nil
            }
            if let expected {
                let color = session.advance(.write(.color, Data(expected)))
                #expect(color)
            }
            #expect(session.next == .settle)
            #expect(session.matches == nil)
        }
        for color in LuminaTint.allCases {
            #expect(color.rgb.count == 3)
            #expect(color.rgb != [0, 0, 0])
        }
    }

    @Test func colorReadbackAndMalformedRefresh() {
        var session = read(Self.sample)
        session.start(.light(.solid, .flame))
        let color = Data([255, 127, 0, 0, 0, 0])
        for step in [LuminaExchange.Step.write(.mode, Data([3])), .write(.color, color), .settle] {
            let advanced = session.advance(step)
            #expect(advanced)
            #expect(session.matches == nil)
        }
        for (field, data) in [(LuminaField.input, Data([2])), (.mode, Data([3])), (.color, color)] {
            let advanced = session.advance(.read(field), data: data)
            #expect(advanced)
        }
        #expect(session.matches == true)
        #expect(session.snapshot?.mode == .solid)
        session.start(nil)
        for field in LuminaField.controls {
            let advanced = session.advance(.read(field), data: field == .mode ? Data([0]) : Self.sample[field])
            #expect(advanced)
        }
        #expect(session.snapshot == nil)
        let allowed = session.start(.light(.off, .ice))
        #expect(!allowed)
    }

    @Test func refreshDoesNotWrite() {
        var session = read(Self.sample)
        session.start(nil)
        #expect(session.next == .read(.input))
        #expect(session.matches == nil)
        for field in LuminaField.controls {
            let accepted = session.advance(.read(field), data: Self.sample[field])
            #expect(accepted)
        }
        #expect(session.snapshot?.mode == .music)
        #expect(session.matches == nil)
        #expect(session.next == nil)
    }
}
