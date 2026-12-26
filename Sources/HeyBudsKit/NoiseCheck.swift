// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

/// No device name, transport identifier, raw packet or address crosses the feedback boundary.
package struct NoiseReport: Equatable {
    package enum Stage: Equatable {
        case manualOff, manualOn, unmatched, readOnly, testOff, testOn, failedOff, failedOn, verified
    }
    package var stage = Stage.manualOff
    package var offReading: NoiseMode?
    package var onReading: NoiseMode?
    package var route: EarbudFamily?
    package var services = Set<EarbudFamily>()

    package var lines: [String] {
        var result = [L("控制通道", "Control session") + " · " + (route?.rawValue ?? L("未连接", "Not connected"))]
        if !services.isEmpty {
            result.append(L("已识别的专用服务", "Recognized services") + " · " + services.map(\.rawValue).sorted().joined(separator: ", "))
        }
        func reading(_ value: NoiseMode?) -> String { value.map(noiseLabel) ?? L("未读到", "Unavailable") }
        if stage != .manualOff {
            result.append(L("用户切到关闭，HeyBuds 读到", "User selected Off, HeyBuds read") + " · " + reading(offReading))
        }
        if stage != .manualOff && stage != .manualOn {
            result.append(L("用户切到降噪，HeyBuds 读到", "User selected ANC, HeyBuds read") + " · " + reading(onReading))
        }
        let summary: String
        switch stage {
        case .manualOff, .manualOn: summary = L("未完成手动切换检查。", "Manual check incomplete.")
        case .unmatched: summary = L("未读到对应变化，未发送控制指令。", "No matching transition. No test commands sent.")
        case .readOnly: summary = L("读到模式变化，尚无可验证的开关。", "Both modes observed. No verified control path.")
        case .testOff: summary = L("两种模式均已读到，未测试开关。", "Both modes observed. Controls untested.")
        case .testOn: summary = L("已确认关闭，尚未测试开启。", "Off confirmed. ANC on not tested.")
        case .failedOff: summary = L("关闭未确认。", "Off could not be confirmed.")
        case .failedOn: summary = L("已确认关闭，开启未确认。", "Off confirmed. ANC on could not be confirmed.")
        case .verified: summary = L("耳机已分别回报关闭和开启成功。", "The device confirmed both Off and ANC on.")
        }
        return result + [summary]
    }
}

@MainActor @Observable package final class NoiseCheck {
    package let device: DeviceCandidate
    private let app: AppModel
    private let sessionID: UUID
    private let modelID: String?
    package private(set) var report: NoiseReport

    package init(device: DeviceCandidate, app: AppModel) {
        self.device = device
        self.app = app
        sessionID = app.sessionID
        modelID = app.model?.id
        let route = app.ready && app.selectedID == device.id ? app.connectionFamily : nil
        report = NoiseReport(route: route, services: device.advertisedControlFamilies)
    }

    package var current: Bool {
        guard app.sessionID == sessionID, app.model?.id == modelID,
              let live = app.candidate, live.id == device.id, live.audioConnected,
              live.classicAddress == device.classicAddress, live.systemAudioOnly == device.systemAudioOnly,
              live.visibility != .nonAudio, live.family == device.family else { return false }
        return true
    }

    package var reading: NoiseMode? {
        guard current, !device.systemAudioOnly, app.ready else { return nil }
        return app.state.noise
    }

    package var canRefresh: Bool {
        current && !device.systemAudioOnly && app.ready && app.session?.canQuery(Command.noise) == true
    }

    private var writable: Bool {
        guard current, !device.systemAudioOnly, app.ready, let model = app.model,
              let route = app.connectionFamily, route == model.family,
              app.overrideID == nil || device.model(in: app.catalog)?.id == model.id,
              app.catalog.model(id: model.id) != nil, !model.raw["familyOnly"].enabled,
              let on = report.onReading, on.group == .anc,
              model.noiseOptions.contains(where: { $0.mode == on }),
              model.noiseOptions.contains(where: { $0.mode == .off }) else { return false }
        return app.canWrite(Command.setNoise, reading: model.isT500 ? nil : Command.noise)
    }

    /// Each press records the user's physical action separately from the app's reading.
    package func recordManualMode() {
        guard current, !app.operationBusy else { return }
        switch report.stage {
        case .manualOff:
            report.offReading = reading
            report.stage = .manualOn
        case .manualOn:
            report.onReading = reading
            guard report.offReading == .off, report.onReading?.group == .anc else {
                report.stage = .unmatched
                return
            }
            report.stage = writable ? .testOff : .readOnly
        default: break
        }
    }

    package var testTarget: NoiseMode? {
        guard writable else { return nil }
        switch report.stage {
        case .testOff where reading == report.onReading: return .off
        case .testOn where reading == .off: return report.onReading
        default: return nil
        }
    }

    /// Reuse the active model's existing writer. Only the user's button initiates a single change.
    package func test() {
        guard let target = testTarget else { return }
        let stage = report.stage
        app.checkNoise(target) { [weak self] confirmed in
            guard let self, self.current, self.report.stage == stage else { return }
            if target == .off { self.report.stage = confirmed ? .testOn : .failedOff }
            else { self.report.stage = confirmed ? .verified : .failedOn }
        }
    }
}
