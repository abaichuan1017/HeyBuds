// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CoreAudio
import HeyBudsBluetooth

enum SpeakerValue: Equatable {
    case volume(Float)
    case edifier(EdifierSetting)
    case source(LuminaInput)
    case lighting(LuminaMode, Data)

    // A test must be reversible using only settings the real controller knows.
    var trial: Self? {
        switch self {
        case .volume(let value):
            guard (0.10...1).contains(value) else { return nil }
            return .volume(value - 0.0625)
        case .edifier(.input(let input)):
            return .edifier(.input(input == 1 ? 2 : 1))
        case .edifier(.backlight(let light)):
            return .edifier(.backlight(.init(timer: light.timer == 0 ? 1 : 0, sensitivity: light.sensitivity)))
        case .source(let source):
            return .source(source == .bluetooth ? .analog : .bluetooth)
        case .lighting(let mode, _):
            guard luminaAction != nil else { return nil }
            // Avoid a write to the color register when trying a different mode.
            return mode == .off ? .lighting(.rainbow, Data(repeating: 0, count: 6)) : .lighting(.off, Data(repeating: 0, count: 6))
        }
    }

    var luminaAction: LuminaAction? {
        switch self {
        case .source(let source): return .input(source)
        case .lighting(let mode, let bytes):
            switch mode {
            case .solid, .breathe:
                guard let tint = LuminaTint.allCases.first(where: { Data($0.rgb + [0, 0, 0]) == bytes }) else { return nil }
                return .light(mode, tint)
            case .aurora: guard bytes == Data([0,0,255,0,255,255]) else { return nil }
            case .music: guard bytes == Data([0,255,255,0,0,255]) else { return nil }
            case .off, .rainbow: guard bytes == Data(repeating: 0, count: 6) else { return nil }
            }
            return .light(mode, .ice)
        default: return nil
        }
    }

    func matches(_ read: Self?, restoring: Bool) -> Bool {
        switch (self, read) {
        case let (.volume(a), .volume(b)): return abs(a - b) < (restoring ? 0.001 : 0.015)
        case let (.lighting(a, color), .lighting(b, actual)): return a == b && (!restoring || color == actual)
        default: return self == read
        }
    }
}

@MainActor enum SpeakerCheck {
    // Never identify a device by RSSI or accept the first of several name
    // matches. Callers still verify the exact peripheral or audio route.
    static func uniqueName(_ name: String, among names: [String]) -> Bool {
        func key(_ value: String) -> String {
            value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        }
        let selected = key(name)
        return !selected.isEmpty && names.filter { key($0) == selected }.count == 1
    }

    enum Exchange {
        case blocked
        case sent(SpeakerValue?)

        var response: SpeakerValue? {
            if case .sent(let value) = self { return value }
            return nil
        }
    }

    // Once dispatched, always attempt the original value. Even a mismatched
    // reply can reflect a cached baseline after a successful write.
    static func run(stopping: () -> Bool, read: () async -> SpeakerValue?,
                    writeAndRead: (SpeakerValue, Bool) async -> Exchange) async -> String {
        let baseline = await read()
        guard !stopping() else { return "stopped" }
        guard let baseline, let target = baseline.trial else { return "failed" }
        guard case let .sent(observed) = await writeAndRead(target, false) else {
            return stopping() ? "stopped" : "failed"
        }
        let restored = await writeAndRead(baseline, true)
        guard baseline.matches(restored.response, restoring: true) else { return "restoreFailed" }
        return target.matches(observed, restoring: false) ? "passed" : "failed"
    }

    // No suspension between the final authorization, default-route check
    // and the write. Restoration follows the original UID, never a new output.
    static func sendVolume(_ value: Float, to route: BluetoothAudioRoute, restoring: Bool,
                           mayStart: () -> Bool,
                           resolve: (UInt32) -> SystemAudio.VolumeEndpoint? = SystemAudio.endpoint,
                           defaultID: () -> UInt32? = currentDefaultID) -> Bool {
        guard (0...1).contains(value), let output = resolve(route.objectID), output.uid == route.uid,
              output.level.writable else { return false }
        if !restoring {
            guard SpeakerValue.volume(output.level.value).trial == .volume(value),
                  mayStart(), defaultID() == route.objectID else { return false }
        }
        output.write(value)
        return true
    }

    nonisolated static func currentDefaultID() -> UInt32? {
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var id: AudioObjectID = 0
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr else { return nil }
        return id
    }

    // HAL UIDs can include a Bluetooth address. Keep the binding in memory.
    enum AudioChoice: Equatable {
        case missing, ambiguous
        case selected(BluetoothAudioRoute, String)
    }

    static func audioChoice(_ outputs: [DeviceCandidate], defaultID: UInt32?) -> AudioChoice {
        guard let defaultID else { return .missing }
        let matches = outputs.filter { $0.audioRoute?.objectID == defaultID }
        guard let output = matches.first, let route = output.audioRoute, !route.uid.isEmpty else { return .missing }
        guard matches.count == 1, uniqueName(output.name, among: outputs.map(\.name)) else { return .ambiguous }
        return .selected(route, output.name)
    }

    static func currentAudio() async -> AudioChoice {
        let outputs = await SystemAudio.Inventory().devices(paired: [])
        return audioChoice(outputs, defaultID: currentDefaultID())
    }
}
