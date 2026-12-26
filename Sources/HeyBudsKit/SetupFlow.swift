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
    package private(set) var scanResult: String?
    package private(set) var warning: String?
    package private(set) var battery: DeviceAdaptation?
    package private(set) var selected: LocalControl?
    package private(set) var completed = false
    @ObservationIgnored private var task: Task<Void, Never>?
    private var run = UUID()
    @ObservationIgnored package var onFinish: ((SetupResults, String?) -> Void)?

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
        var available = (first + link.service.controls.filter { !first.contains($0) }).filter(link.eligible)
        if case .restore(let key, _, _) = link.trial, !available.contains(key) { available.insert(key, at: 0) }
        return available
    }
    package var active: LocalControl? {
        if case .restore(let key, _, _) = link?.trial { return key }
        let options = choices
        if let selected, options.contains(selected) { return selected }
        return options.first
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
    package var identityWarning: String? {
        guard let device = app.candidate, device.audioConnected, device.controlKey == nil else { return nil }
        return L("无法确认这台设备的蓝牙身份。请在系统设置中允许 HeySound Helper 使用蓝牙，确认耳机已配对后刷新设备。",
                 "The Bluetooth identity is unavailable. Allow Bluetooth access for HeySound Helper in System Settings, confirm pairing, then refresh devices.")
    }

    package func start(batteryOnly: Bool = false) {
        guard device == nil, let choice = app.candidate, choice.audioConnected,
              choice.automaticallyVisible, choice.controlKey != nil else { return }
        app.setupResults = SetupResults()
        device = choice
        checked = false
        completed = false
        warning = nil
        scanResult = nil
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
    package var canCheckOtherServices: Bool {
        !busy && link?.awaitingRestore != true && app.pendingRestorations.isEmpty
    }

    package func retry() {
        guard !busy, let current, link == nil || canCheckOtherServices else { return }
        guard app.unlisted(current) else { app.connect(); return }
        app.error = nil
        scanResult = nil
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
        let checkingAlternatives = link != nil
        // Avoid a slow full SDP query when a dedicated service is already known.
        if forceRefresh || !original.localServices.contains(where: { $0.family != nil }) {
            _ = await app.findLocalServices(original)
        }
        guard run == token, !Task.isCancelled, let current else { return }
        checked = true
        if let link {
            let others = current.localServices.filter { $0 != link.service }
            scanResult = others.isEmpty ?
                L("未找到其他可用服务。", "No other supported services were found.") :
                L("可在蓝牙状态中选择其他服务。", "Select another service under Bluetooth status.")
            return
        }
        // Losing the previous service during discovery is not consent to switch.
        if checkingAlternatives {
            app.error = L("原服务已断开。请重新测试或选择其他服务，已保存的适配会保留。",
                          "The previous service disconnected. Retry or choose another service. Your saved setup is intact.")
            return
        }
        if let service = app.applicableProfile(current)?.service ?? current.localServices.first { use(service) }
    }
    package func use(_ service: LocalService) {
        guard let current, current.localServices.contains(service), !app.connecting, !app.operationBusy,
              link == nil || canCheckOtherServices else { return }
        selected = nil
        completed = false
        scanResult = nil
        app.learn(service, for: current)
    }
    package func recheckController() {
        guard device != nil, app.legacyControllerRunning else { return }
        let reason = L("旧版 HeyBuds 正在运行，适配已停止。请退出旧版后重试。",
                       "An older HeyBuds app is running. Quit it before resuming setup.")
        finish(reason: reason)
    }

    package func advance() {
        guard !busy, let key = active, let link, !link.awaitingRestore else { return }
        if case .test(_, let target, let original) = link.trial {
            app.setupResults.record(key, [target, original], "skipped")
        } else {
            app.setupResults.record(key, [], "skipped")
        }
        choose(next)
    }

    package func stop() { finish(reason: nil) }

    private func finish(reason: String?) {
        guard let device else { return }
        var summary = app.setupResults
        if let battery {
            // beginSetup has verified the original audio route. A profile from
            // an earlier run is not evidence of a fresh two-reading test.
            summary.results["connection"] = "passed"
            summary.results["battery"] = battery.resultForThisRun
        } else if current != nil && app.ready {
            summary.connected(app: app)
        } else if checked && !busy && summary.results["connection"] != "passed" {
            summary.results["connection"] = "failed"
        }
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
        var messages = [reason].compactMap { $0 }
        if needsRestore {
            messages.append(L("已停止。请在耳机上核对并恢复原设置。","Stopped. Check and restore the previous setting on your headphones."))
        }
        if unsaved { messages.append(L("未保存的更改未启用。","Unsaved changes were not enabled.")) }
        if retained { messages.append(L("已保存的项目可在 HeyBuds 使用。","Saved controls are available in HeyBuds.")) }
        warning = messages.isEmpty ? nil : messages.joined(separator: " ")
        onFinish?(summary, warning)
    }
}
