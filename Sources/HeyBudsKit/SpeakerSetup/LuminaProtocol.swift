// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from HeySpeaker 682569d. Protocol observations:
// https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/PROTOCOL.md
import Foundation
import CoreBluetooth

// The short suffixes here belong to the vendor's 128-bit namespace, except DIS.
// See LUMINA.md for the packet observations and firmware boundary.
enum LuminaField: String, CaseIterable {
    case maker = "2A29", model = "2A24", firmware = "2A26"
    case input = "FD2", mode = "FF2", color = "FF3"

    static let controls: [Self] = [.input, .mode, .color]
    private static func uuid(_ id: String) -> CBUUID {
        CBUUID(string: id.count == 3 ? "DA6D0\(id)-0D18-442C-BABE-F85B5BAA6F11" : id)
    }
    var uuid: CBUUID { Self.uuid(rawValue) }
    var service: CBUUID {
        switch self {
        case .maker, .model, .firmware: Self.uuid("180A")
        case .input: Self.uuid("FD1")
        case .mode, .color: Self.uuid("FE1")
        }
    }
    func accepts(_ properties: CBCharacteristicProperties) -> Bool {
        properties.contains(.read) && (!Self.controls.contains(self) || properties.contains(.write))
    }
}

enum LuminaInput: UInt8, CaseIterable {
    case bluetooth = 0, analog, pc, usb
}

enum LuminaMode: UInt8, CaseIterable {
    case rainbow = 1, breathe, solid, aurora, music, off

    var tintable: Bool { self == .solid || self == .breathe }
}

// Restrict colors to known non-black output. Black is not the power-off command.
enum LuminaTint: CaseIterable {
    case ice, lilac, pink, flame, mint, white
    var rgb: [UInt8] {
        switch self {
        case .ice: [0, 170, 255]
        case .lilac: [144, 76, 255]
        case .pink: [255, 0, 127]
        case .flame: [255, 127, 0]
        case .mint: [0, 255, 155]
        case .white: [255, 255, 255]
        }
    }
}

struct LuminaSnapshot: Equatable {
    let input: LuminaInput
    let mode: LuminaMode
    let color: Data

    init?(_ values: [LuminaField: Data]) {
        guard values[.maker] == Data("Klipsch Group, Inc.".utf8),
              values[.model] == Data("1073451".utf8),
              values[.firmware] == Data("1.0.1".utf8),
              let source = values[.input], source.count == 1,
              let input = LuminaInput(rawValue: source[source.startIndex]),
              let effect = values[.mode], effect.count == 1,
              let mode = LuminaMode(rawValue: effect[effect.startIndex]),
              let color = values[.color], color.count == 6 else { return nil }
        self.input = input
        self.mode = mode
        self.color = color
    }
}

enum LuminaAction {
    case input(LuminaInput), light(LuminaMode, LuminaTint)

    // Mode changes clear the color register. Restore it on the same connection
    // after the mode write completes. Music and Aurora use distinct preset pairs.
    fileprivate var frames: [(LuminaField, Data)] {
        switch self {
        case .input(let input): return [(.input, Data([input.rawValue]))]
        case let .light(mode, tint):
            var frames: [(LuminaField, Data)] = [(.mode, Data([mode.rawValue]))]
            switch mode {
            case .solid, .breathe: frames.append((.color, Data(tint.rgb + [0, 0, 0])))
            case .aurora: frames.append((.color, Data([0, 0, 255, 0, 255, 255])))
            case .music: frames.append((.color, Data([0, 255, 255, 0, 0, 255])))
            case .rainbow, .off: break
            }
            return frames
        }
    }
}

// Only a complete, validated read can unlock a write. An ACK advances one
// operation but never changes the displayed values or establishes confirmation.
struct LuminaExchange {
    enum Step: Equatable {
        case read(LuminaField), write(LuminaField, Data), settle
    }
    private var values: [LuminaField: Data] = [:]
    private var expected: [LuminaField: Data] = [:]
    private var steps = LuminaField.allCases.map(Step.read)
    var next: Step? { steps.first }
    var snapshot: LuminaSnapshot? { steps.isEmpty ? LuminaSnapshot(values) : nil }
    var matches: Bool? {
        guard snapshot != nil, !expected.isEmpty else { return nil }
        return expected.allSatisfy { values[$0.key] == $0.value }
    }

    @discardableResult
    mutating func start(_ action: LuminaAction?) -> Bool {
        guard snapshot != nil else { return false }
        let frames = action?.frames ?? []
        expected = Dictionary(uniqueKeysWithValues: frames)
        steps = frames.map(Step.write)
        if !frames.isEmpty { steps.append(.settle) }
        steps += LuminaField.controls.map(Step.read)
        return true
    }

    mutating func advance(_ step: Step, data: Data? = nil) -> Bool {
        guard next == step else { return false }
        if case .read(let field) = step {
            guard let data else { return false }
            values[field] = data
        }
        steps.removeFirst()
        return true
    }
}
