import AppKit
import Testing
@testable import HeySpeaker

@MainActor
struct PresentationTests {
    @Test func statusAndAlertsUseSpeakerSymbols() {
        for icon in SpeakerIcon.allCases {
            #expect(icon.symbol.hasPrefix("hifispeaker"))
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil)
            #expect(icon.image.isTemplate)
        }
        let events: [AudioEvent] = [.connected("System name"), .disconnected("System name"),
                                    .volume("System name", 0.345, false), .volume("System name", 0, true)]
        for event in events {
            #expect(event.name == "System name")
            #expect(event.symbol.hasPrefix("hifispeaker"))
            #expect(NSImage(systemSymbolName: event.symbol, accessibilityDescription: nil) != nil)
        }
        #expect(events[2].message.contains("35%"))
        #expect(!events[3].message.contains("%"))
    }

    @Test func menuFollowsAudioAndUserMarkedOutputs() throws {
        let state = SpeakerSession(demo: true)
        #expect(state.icon == .speaker)
        state.audio.toggleMute()
        #expect(state.icon == .muted)
        state.audio.toggleMute()
        #expect(state.icon == .speaker)
        state.audio.setVolume(0)
        #expect(state.icon == .muted)
        let unknown = try #require(state.audio.outputs.first { !$0.isSpeaker })
        state.audio.select(unknown)
        #expect(state.icon == .otherOutput)
        state.toggle(unknown)
        #expect(state.icon == .speaker)
        #expect(state.audio.markedUIDs == [unknown.uid])
        state.toggle(unknown)
        #expect(state.audio.markedUIDs.isEmpty)
        #expect(state.icon == .otherOutput)
    }

    @Test func changingPagesLeavesMacRouteAlone() {
        let state = SpeakerSession(demo: true)
        let original = state.audio.current
        state.page = .edifier
        state.page = .lumina
        #expect(!state.edifier.active)
        state.page = .home
        #expect(state.audio.current == original)
    }
}
