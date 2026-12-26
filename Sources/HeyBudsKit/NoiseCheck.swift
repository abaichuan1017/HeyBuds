// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import HeyBudsBluetooth
import HeyBudsProtocol

/// Only the result of a verified pair can enter the setup summary.
package struct NoiseReport: Equatable {
    package enum Stage: Equatable {
        case recordTarget, recordOriginal, unmatched, readOnly, testTargetMode, restoreOriginal, changeFailed, restoreFailed, verified
    }
    package var stage = Stage.recordTarget
    package var targetReading: NoiseMode?
    package var originalReading: NoiseMode?
}

@MainActor @Observable package final class NoiseCheck {
    package let device: DeviceCandidate
    private let app: AppModel
    private let sessionID: UUID
    private let modelID: String?
    package private(set) var report: NoiseReport

    package let first: NoiseMode
    package let second: NoiseMode
    package init(device: DeviceCandidate, app: AppModel, first: NoiseMode = .off, second: NoiseMode = .anc) {
        self.first = first
        self.second = second
        self.device = device
        self.app = app
        sessionID = app.sessionID
        modelID = app.model?.id
        report = NoiseReport()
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
              let original = report.originalReading, original.group == second,
              let target = report.targetReading, target.group == first,
              model.noiseOptions.contains(where: { $0.mode == original }),
              model.noiseOptions.contains(where: { $0.mode == target }) else { return false }
        return app.canWrite(Command.setNoise, reading: model.isT500 ? nil : Command.noise)
    }

    /// Each press records the user's physical action separately from the app's reading.
    package func recordManualMode() {
        guard current, !app.operationBusy else { return }
        switch report.stage {
        case .recordTarget:
            report.targetReading = reading
            report.stage = .recordOriginal
        case .recordOriginal:
            report.originalReading = reading
            guard [.off, .anc, .transparency].contains(first), [.off, .anc, .transparency].contains(second),
                  first != second, report.targetReading?.group == first, report.originalReading?.group == second else {
                report.stage = .unmatched
                return
            }
            report.stage = writable ? .testTargetMode : .readOnly
        default: break
        }
    }

    package var testTarget: NoiseMode? {
        guard writable else { return nil }
        switch report.stage {
        case .testTargetMode where reading == report.originalReading: return report.targetReading
        case .restoreOriginal where reading == report.targetReading: return report.originalReading
        default: return nil
        }
    }

    /// Reuse the active model's existing writer. Only the user's button initiates a single change.
    package func test() {
        guard let target = testTarget, let source = reading else { return }
        let stage = report.stage
        app.checkNoise(target, from: source, restoring: stage == .restoreOriginal) { [weak self] confirmed in
            guard let self, self.current, self.report.stage == stage else { return }
            if stage == .testTargetMode { self.report.stage = confirmed ? .restoreOriginal : .changeFailed }
            else { self.report.stage = confirmed ? .verified : .restoreFailed }
        }
    }
}
