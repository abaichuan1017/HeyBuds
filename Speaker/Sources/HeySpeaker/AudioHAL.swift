import Foundation
import CoreAudio
import AudioToolbox

private let outputScope = kAudioObjectPropertyScopeOutput
private let systemAudio = AudioObjectID(kAudioObjectSystemObject)

/// The only writable values are 32-bit HAL scalars. No stream, tap or IOProc
/// is created. All callbacks are delivered to the main queue.
private struct AudioProperty: Equatable {
    let id: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope

    init(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.id = id
        self.selector = selector
        self.scope = scope
    }

    var address: AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    var uint: UInt32? {
        var key = address, size: UInt32 = 4, value: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr, size == 4 else { return nil }
        return value
    }

    var string: String? {
        var key = address, value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr,
              let result = value?.takeRetainedValue() else { return nil }
        return result as String
    }

    var ids: [AudioObjectID]? {
        var key = address, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &key, 0, nil, &size) == noErr, size % 4 == 0 else { return nil }
        guard size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size / 4))
        let status = list.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(id, &key, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return nil }
        return Array(list.prefix(Int(size / 4)))
    }

    var writable: Bool {
        var key = address, result: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &key, &result) == noErr && result.boolValue
    }

    func write(_ raw: UInt32) -> Bool {
        var key = address, value = raw
        return writable && AudioObjectSetPropertyData(id, &key, 0, nil, 4, &value) == noErr
    }
}

private final class AudioObservation {
    let property: AudioProperty
    let handler: AudioObjectPropertyListenerBlock

    init?(_ property: AudioProperty, update: @escaping @MainActor () -> Void) {
        self.property = property
        self.handler = { _, _ in MainActor.assumeIsolated { update() } }
        var address = property.address
        guard AudioObjectAddPropertyListenerBlock(property.id, &address, .main, handler) == noErr else { return nil }
    }

    deinit {
        var address = property.address
        AudioObjectRemovePropertyListenerBlock(property.id, &address, .main, handler)
    }
}

@MainActor
final class AudioHAL: AudioBackend {
    var devicesChanged: (() -> Void)?
    var levelsChanged: (() -> Void)?
    private let devices = AudioProperty(systemAudio, kAudioHardwarePropertyDevices)
    private let systemOutput = AudioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice)
    private var systemListeners: [AudioObservation] = []
    private var levelListeners: [AudioObservation] = []
    private var monitored: AudioOutput?
    private var volume: AudioProperty?
    private var mute: AudioProperty?

    init() {
        systemListeners = [devices, systemOutput].compactMap { property in
            AudioObservation(property) { [weak self] in self?.devicesChanged?() }
        }
    }

    var defaultID: UInt32? { systemOutput.uint }

    func outputs() -> [AudioOutput]? {
        devices.ids?.compactMap { id in
            guard let streams = AudioProperty(id, kAudioDevicePropertyStreams, outputScope).ids,
                  !streams.isEmpty,
                  AudioProperty(id, kAudioDevicePropertyDeviceIsAlive).uint != 0,
                  AudioProperty(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, outputScope).uint != 0,
                  let uid = AudioProperty(id, kAudioDevicePropertyDeviceUID).string, !uid.isEmpty,
                  let name = AudioProperty(id, kAudioObjectPropertyName).string else { return nil }
            let terminalTypes = streams.compactMap { AudioProperty($0, kAudioStreamPropertyTerminalType).uint }
            let transport = AudioProperty(id, kAudioDevicePropertyTransportType).uint
            return AudioOutput(id: id, name: name, connection: Self.connection(transport),
                               isSpeaker: Self.isSpeaker(terminalTypes), uid: uid)
        }
    }

    static func isSpeaker(_ types: [UInt32]) -> Bool {
        !types.contains(kAudioStreamTerminalTypeHeadphones) &&
        types.contains { $0 == kAudioStreamTerminalTypeSpeaker || $0 == kAudioStreamTerminalTypeLFESpeaker ||
                        $0 == kAudioStreamTerminalTypeReceiverSpeaker }
    }

    static func connection(_ transport: UInt32?) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return tr("内置", "Built-in")
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return tr("蓝牙", "Bluetooth")
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeVirtual: return tr("虚拟", "Virtual")
        case kAudioDeviceTransportTypeAggregate: return tr("聚合", "Aggregate")
        default: return tr("音频输出", "Audio output")
        }
    }

    func monitor(_ output: AudioOutput?) {
        // Prefer the system virtual main volume, which preserves L/R balance
        // on devices that expose individual channel controls.
        let volumeProperty = output.flatMap { device in
            [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar]
                .map { AudioProperty(device.id, $0, outputScope) }.first { $0.uint != nil }
        }
        let muteProperty = output.map { AudioProperty($0.id, kAudioDevicePropertyMute, outputScope) }
        guard output != monitored || volumeProperty != volume || muteProperty != mute else { return }
        monitored = output
        volume = volumeProperty
        mute = muteProperty
        levelListeners = [volume, mute].compactMap { property in
            guard let property, property.uint != nil else { return nil }
            return AudioObservation(property) { [weak self] in self?.levelsChanged?() }
        }
    }

    func levels(_ output: AudioOutput) -> AudioLevels {
        guard output == monitored else { return AudioLevels() }
        let value: Double? = volume?.uint.flatMap {
            let number = Float(bitPattern: $0)
            return (0...1).contains(number) ? Double(number) : nil
        }
        let muted = mute?.uint.map { $0 != 0 }
        return AudioLevels(volume: value, muted: muted,
                           canSetVolume: value != nil && volume?.writable == true,
                           canMute: muted != nil && mute?.writable == true)
    }

    func select(_ output: AudioOutput) -> Bool {
        matches(output) && systemOutput.write(output.id)
    }

    func setVolume(_ value: Double, on output: AudioOutput) -> Bool {
        guard output == monitored, defaultID == output.id, matches(output), (0...1).contains(value) else { return false }
        return volume?.write(Float(value).bitPattern) == true
    }

    func setMute(_ value: Bool, on output: AudioOutput) -> Bool {
        guard output == monitored, defaultID == output.id, matches(output) else { return false }
        return mute?.write(value ? 1 : 0) == true
    }

    private func matches(_ output: AudioOutput) -> Bool {
        AudioProperty(output.id, kAudioDevicePropertyDeviceUID).string == output.uid
    }
}
