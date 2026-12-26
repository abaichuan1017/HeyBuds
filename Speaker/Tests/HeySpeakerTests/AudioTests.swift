import CoreAudio
import Testing
@testable import HeySpeaker

@MainActor
struct AudioTests {
    @Test func classifiesOnlyExplicitSpeakerTerminals() {
        #expect(AudioHAL.isSpeaker([kAudioStreamTerminalTypeSpeaker]))
        #expect(AudioHAL.isSpeaker([kAudioStreamTerminalTypeLFESpeaker]))
        #expect(AudioHAL.isSpeaker([kAudioStreamTerminalTypeReceiverSpeaker]))
        #expect(!AudioHAL.isSpeaker([kAudioStreamTerminalTypeHeadphones, kAudioStreamTerminalTypeSpeaker]))
        #expect(!AudioHAL.isSpeaker([kAudioStreamTerminalTypeLine]))
        #expect(!AudioHAL.isSpeaker([kAudioStreamTerminalTypeUnknown]))
        #expect(!AudioHAL.isSpeaker([]))
        #expect(AudioHAL.connection(kAudioDeviceTransportTypeUSB) == "USB")
    }

    @Test func noEventsOnRefreshRenameOrDefaultChange() throws {
        let backend = AudioDemo(), model = AudioModel(backend: backend)
        var events: [AudioEvent] = []
        model.onEvent = { events.append($0) }
        model.refresh()
        let item = try #require(model.current)
        backend.devices?[0] = .init(id: 19, name: "Renamed", connection: item.connection,
                                    isSpeaker: true, uid: item.uid)
        backend.defaultID = 19
        backend.devicesChanged?()
        #expect(model.current?.name == "Renamed")
        model.select(item)
        #expect(backend.defaultID == 19)
        model.select(model.outputs[1])
        #expect(model.current == model.outputs[1])
        #expect(model.volume == 0.35)
        #expect(events.isEmpty)
    }

    @Test func speakerAndManuallyIncludedDeviceEvents() throws {
        let backend = AudioDemo(), model = AudioModel(backend: backend)
        let first = try #require(model.current)
        let unknown = model.outputs[2]
        var events: [AudioEvent] = []
        model.onEvent = { events.append($0) }
        backend.devices?.removeAll { $0.uid == unknown.uid }
        backend.devicesChanged?()
        #expect(events.isEmpty)
        model.markedUIDs.insert(unknown.uid)
        backend.devices?.append(unknown)
        backend.devicesChanged?()
        backend.settings[unknown.id] = AudioLevels(volume: 0.2, muted: false, canSetVolume: true)
        model.select(unknown)
        model.setVolume(0.8)
        backend.devices?.removeAll { $0 == unknown || $0 == first }
        backend.devicesChanged?()
        #expect(events == [.connected(unknown.name), .volume(unknown.name, 0.8, false),
                           .disconnected(first.name), .disconnected(unknown.name)])
        #expect(model.current == nil)
        #expect(!model.canSetVolume && !model.canMute)
    }

    @Test func volumeMuteReadbackAndCoalescing() throws {
        let backend = AudioDemo(), model = AudioModel(backend: backend)
        let name = try #require(model.current?.name)
        var events: [AudioEvent] = []
        model.onEvent = { events.append($0) }
        model.setVolume(.nan)
        model.setVolume(.infinity)
        #expect(model.volume == 0.42)
        model.setVolume(1.2)
        backend.levelsChanged?()
        model.setVolume(0.999)
        model.toggleMute()
        backend.levelsChanged?()
        model.setVolume(-0.1)
        #expect(events == [.volume(name, 1, false), .volume(name, 0.999, true), .volume(name, 0, true)])
        #expect(model.muted == true && model.volume == 0)
    }

    @Test func fixedOutputAndStaleRouteAreNeverWritten() {
        let backend = AudioDemo(), model = AudioModel(backend: backend)
        backend.defaultID = 3
        model.setVolume(1)
        #expect(model.errorMessage != nil)
        #expect(backend.settings[1]?.volume == 0.42)
        #expect(model.current?.id == 3 && !model.canSetVolume && !model.canMute)
        model.toggleMute()
        model.setVolume(1)
        #expect(model.muted == nil && model.volume == nil)
        #expect(backend.settings[3] == nil)
    }

    @Test func enumerationFailureAndRecoveryAreSilent() {
        let backend = AudioDemo(), model = AudioModel(backend: backend)
        let original = backend.devices
        var events: [AudioEvent] = []
        model.onEvent = { events.append($0) }
        backend.devices = nil
        backend.devicesChanged?()
        #expect(model.errorMessage != nil)
        #expect(model.current == nil && model.outputs.isEmpty)
        backend.devices = original
        backend.devicesChanged?()
        #expect(model.errorMessage == nil)
        #expect(model.volume == 0.42)
        #expect(events.isEmpty)
    }
}
