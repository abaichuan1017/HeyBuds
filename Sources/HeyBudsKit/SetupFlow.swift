// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

/// A run is bound to the user's explicit device choice, never the next default
/// output. Only completed controls survive a stop, disconnect or process exit.
@MainActor @Observable package final class SetupFlow {
    package let app: AppModel
    package private(set) var device: DeviceCandidate?
    package private(set) var scanning = false
    package private(set) var checked = false
    package private(set) var warning: String?
    package private(set) var battery: DeviceAdaptation?
    package private(set) var selected: LocalControl?
    package private(set) var completed = false
    @ObservationIgnored private var task: Task<Void, Never>?
    private var run = UUID()

    package init(app: AppModel) { self.app = app }

    package var current: DeviceCandidate? {
        guard let device, let live = app.candidate, app.setupDeviceID == device.id,
              live.id == device.id, device.controlKey == live.controlKey, live.audioConnected else { return nil }
        return live
    }
    package var link: LocalSession? {
        guard current != nil, app.ready else { return nil }
        return app.localSession
    }
    package var saved: LocalProfile? { (device ?? app.candidate).flatMap(app.localProfiles.saved) }
    package var busy: Bool { scanning || app.connecting || app.operationBusy || link?.busy == true }
    package var choices: [LocalControl] {
        guard let link else { return [] }
        let first: [LocalControl] = [.listening, .dual]
        return (first + link.service.controls.filter { !first.contains($0) }).filter(link.eligible)
    }
    package var active: LocalControl? {
        if let selected { return choices.contains(selected) ? selected : nil }
        return choices.first
    }
    package var next: LocalControl? {
        guard let active, let index = choices.firstIndex(of: active) else { return nil }
        return choices.dropFirst(index + 1).first
    }
    package var recordingModes: [NoiseMode] {
        var modes: [NoiseMode] = [.off, .anc, .transparency]
        if link?.service.family == .oppo && (app.state.noise == .adaptive ||
            saved?.verified[.listening]?.contains(.mode(.adaptive)) == true) { modes.append(.adaptive) }
        return modes
    }
    package var proposedMode: NoiseMode? {
        guard active == .listening, let link else { return nil }
        switch link.trial {
        case .idle: return app.state.noise?.group ?? .off
        case .first(_, .mode(let previous)):
            let verified = link.profile.verified[.listening] ?? []
            let options = recordingModes.filter { $0 != previous.group }
            return options.first { mode in
                !verified.contains { if case .mode(let seen) = $0 { return mode == seen.group }; return false }
            } ?? options.first
        default: return nil
        }
    }
    package func choose(_ key: LocalControl?) {
        guard !busy, link?.awaitingRestore != true, key.map(choices.contains) != false else { return }
        link?.resetTrial()
        app.error = nil
        selected = key
        completed = key == nil
    }
    package func start(batteryOnly: Bool = false) {
        guard device == nil, let choice = app.candidate, choice.audioConnected,
              choice.automaticallyVisible else { return }
        device = choice
        checked = false
        completed = false
        warning = nil
        app.error = nil
        let token = UUID()
        run = token
        scanning = true
        task = Task { [weak self] in
            guard let self else { return }
            defer { if token == run { scanning = false; task = nil } }
            guard await app.beginSetup(choice) else {
                if token == run {
                    device = nil
                    if app.error == nil { warning = L("连接已变化，请重新选择耳机。","The connection changed. Select your headphones again.") }
                }
                return
            }
            guard token == run, !Task.isCancelled, let device = current else { return }
            if batteryOnly {
                battery = DeviceAdaptation(device: device, app: app)
            } else if app.unlisted(device) {
                await detect(device, forceRefresh: false, token: token)
            } else {
                // Listed models keep their own verified transport and writer.
                checked = true
                app.connect()
            }
        }
    }
    package func retry() {
        guard !busy, let current, link?.awaitingRestore != true else { return }
        guard app.unlisted(current) else { app.connect(); return }
        app.error = nil
        let token = run
        scanning = true
        task = Task { [weak self] in
            guard let self else { return }
            defer { if token == run { scanning = false; task = nil } }
            await detect(current, forceRefresh: true, token: token)
        }
    }
    private func detect(_ original: DeviceCandidate, forceRefresh: Bool, token: UUID) async {
        guard app.matchesForLearning(original) else { checked = true; return }
        // Avoid a slow full SDP query when a dedicated service is already known.
        if forceRefresh || !original.localServices.contains(where: { $0.family != nil }) {
            _ = await app.findLocalServices(original)
        }
        guard run == token, !Task.isCancelled, let current else { return }
        checked = true
        guard link == nil, let service = app.applicableProfile(current)?.service ?? current.localServices.first else { return }
        use(service)
    }
    package func use(_ service: LocalService) {
        guard let current, current.localServices.contains(service), !app.connecting, !app.operationBusy,
              link?.awaitingRestore != true else { return }
        selected = nil
        completed = false
        app.learn(service, for: current)
    }
    package func stop() {
        guard let device else { return }
        let needsRestore = app.setupMayNeedRestore || link?.awaitingRestore == true || app.operation == .write || app.pendingNoise != nil
        let unsaved = link.map { !$0.profile.verified.isEmpty && $0.profile != saved } ?? false
        let retained = app.localProfiles.saved(for: device) != nil || app.localBatteries.profile(for: device) != nil
        run = UUID()
        task?.cancel()
        task = nil
        app.endSetup()
        self.device = nil
        battery = nil
        selected = nil
        scanning = false
        checked = false
        completed = false
        app.error = nil
        var messages: [String] = []
        if needsRestore {
            messages.append(L("已停止。请在耳机上核对并恢复原设置。","Stopped. Check and restore the previous setting on your headphones."))
        }
        if unsaved { messages.append(L("未保存的更改未启用。","Unsaved changes were not enabled.")) }
        if retained { messages.append(L("已保存的项目可在 HeyBuds 使用。","Saved controls are available in HeyBuds.")) }
        warning = messages.isEmpty ? nil : messages.joined(separator: " ")
    }
}
