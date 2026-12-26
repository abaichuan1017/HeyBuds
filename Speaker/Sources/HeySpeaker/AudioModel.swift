import Combine
import Foundation

struct AudioOutput: Identifiable, Equatable {
    let id: UInt32
    let name: String
    let connection: String
    let isSpeaker: Bool
    let uid: String
}

enum AudioEvent: Equatable {
    case connected(String)
    case disconnected(String)
    case volume(String, Double, Bool)
}

struct AudioLevels: Equatable {
    var volume: Double?
    var muted: Bool?
    var canSetVolume = false
    var canMute = false
}

@MainActor
protocol AudioBackend: AnyObject {
    var devicesChanged: (() -> Void)? { get set }
    var levelsChanged: (() -> Void)? { get set }
    var defaultID: UInt32? { get }
    func outputs() -> [AudioOutput]?
    func monitor(_ output: AudioOutput?)
    func levels(_ output: AudioOutput) -> AudioLevels
    func select(_ output: AudioOutput) -> Bool
    func setVolume(_ value: Double, on output: AudioOutput) -> Bool
    func setMute(_ value: Bool, on output: AudioOutput) -> Bool
}

@MainActor
final class AudioModel: ObservableObject {
    @Published private(set) var outputs: [AudioOutput] = []
    @Published private(set) var current: AudioOutput?
    @Published private var levels = AudioLevels()
    @Published private(set) var errorMessage: String?
    var volume: Double? { levels.volume }
    var muted: Bool? { levels.muted }
    var canSetVolume: Bool { levels.canSetVolume }
    var canMute: Bool { levels.canMute }
    var markedUIDs: Set<String> = []
    var onEvent: ((AudioEvent) -> Void)?

    private let backend: AudioBackend
    private var hasBaseline = false

    convenience init(demo: Bool = false) {
        if demo { self.init(backend: AudioDemo()) }
        else { self.init(backend: AudioHAL()) }
    }

    init(backend: AudioBackend) {
        self.backend = backend
        backend.devicesChanged = { [weak self] in self?.refresh() }
        backend.levelsChanged = { [weak self] in self?.updateLevels() }
        refresh()
    }

    private func shouldNotify(_ output: AudioOutput) -> Bool {
        output.isSpeaker || markedUIDs.contains(output.uid)
    }

    func refresh() {
        guard let found = backend.outputs() else {
            hasBaseline = false
            outputs = []
            current = nil
            levels = AudioLevels()
            backend.monitor(nil)
            errorMessage = tr("无法读取 Mac 音频输出", "Couldn’t read Mac audio outputs")
            return
        }
        errorMessage = nil
        let old = outputs
        let active = backend.defaultID
        let selected = found.first { $0.id == active }
        if found != old { outputs = found }
        if current != selected { current = selected }
        backend.monitor(selected)
        updateLevels(notify: false)

        // HAL IDs can change when a driver reloads. Only a UID change represents
        // a device arriving/leaving, not a rename or a change of default output.
        defer { hasBaseline = true }
        guard hasBaseline else { return }
        for item in old where shouldNotify(item) && !found.contains(where: { $0.uid == item.uid }) {
            onEvent?(.disconnected(item.name))
        }
        for item in found where shouldNotify(item) && !old.contains(where: { $0.uid == item.uid }) {
            onEvent?(.connected(item.name))
        }
    }

    private func updateLevels(notify: Bool = true) {
        let previous = levels
        let next = current.map { backend.levels($0) } ?? AudioLevels()
        guard previous != next else { return }
        levels = next
        guard notify, let current, shouldNotify(current),
              let volume = next.volume, let prior = previous.volume,
              (prior * 100).rounded() != (volume * 100).rounded() || previous.muted != next.muted else { return }
        onEvent?(.volume(current.name, volume, next.muted ?? false))
    }

    func select(_ output: AudioOutput) {
        guard output != current, outputs.contains(output) else { return }
        let result = backend.select(output)
        refresh()
        if !result { errorMessage = tr("无法切换 Mac 输出", "Couldn’t switch Mac output") }
    }

    func setVolume(_ value: Double) {
        guard value.isFinite, canSetVolume, let current else { return }
        finish(backend.setVolume(min(1, max(0, value)), on: current))
    }

    func toggleMute() {
        guard canMute, let current, let muted else { return }
        finish(backend.setMute(!muted, on: current))
    }

    private func finish(_ accepted: Bool) {
        if accepted {
            errorMessage = nil
            updateLevels()
        } else {
            refresh()
            errorMessage = tr("无法调整此输出，请检查音频设置", "Can’t adjust this output. Check Sound settings.")
        }
    }
}

// The preview never creates HAL listeners and never changes the Mac's output.
@MainActor
final class AudioDemo: AudioBackend {
    var devicesChanged: (() -> Void)?
    var levelsChanged: (() -> Void)?
    var defaultID: UInt32? = 1
    var devices: [AudioOutput]? = [
        .init(id: 1, name: "ProMedia Lumina 2.1", connection: "USB", isSpeaker: true, uid: "demo-usb"),
        .init(id: 2, name: tr("MacBook Air 扬声器", "MacBook Air Speakers"),
              connection: tr("内置", "Built-in"), isSpeaker: true, uid: "demo-builtin"),
        .init(id: 3, name: "Studio Display", connection: "DisplayPort", isSpeaker: false, uid: "demo-display")
    ]
    var settings = [UInt32(1): AudioLevels(volume: 0.42, muted: false, canSetVolume: true, canMute: true),
                    UInt32(2): AudioLevels(volume: 0.35, muted: false, canSetVolume: true, canMute: true)]
    func outputs() -> [AudioOutput]? { devices }
    func monitor(_ output: AudioOutput?) {}
    func levels(_ output: AudioOutput) -> AudioLevels { settings[output.id] ?? AudioLevels() }
    func select(_ output: AudioOutput) -> Bool {
        guard devices?.contains(output) == true else { return false }
        defaultID = output.id
        return true
    }
    func setVolume(_ value: Double, on output: AudioOutput) -> Bool {
        guard output.id == defaultID else { return false }
        settings[output.id]?.volume = value
        return true
    }
    func setMute(_ value: Bool, on output: AudioOutput) -> Bool {
        guard output.id == defaultID else { return false }
        settings[output.id]?.muted = value
        return true
    }
}
