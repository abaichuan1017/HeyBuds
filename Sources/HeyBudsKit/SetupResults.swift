// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsBluetooth
import HeyBudsProtocol

/// A per-run summary, intentionally separate from the persistent local profile.
/// Never attribute controls saved in an earlier run to the current test.
package struct SetupResults: Equatable {
    package var model: String
    package var firmware: String?
    package var results: [String: String]

    package init(model: String = "Generic Bluetooth Headphones", firmware: String? = nil,
                 results: [String: String] = ["connection": "stopped"]) {
        self.model = model
        self.firmware = firmware
        self.results = results
    }

    @MainActor mutating func connected(app: AppModel) {
        results["connection"] = "passed"
        guard app.localSession == nil, let id = app.model?.id,
              let known = app.catalog.model(id: id), !known.raw["familyOnly"].enabled,
              known.family == app.connectionFamily,
              app.overrideID == nil || app.candidate?.model(in: app.catalog)?.id == id else { return }
        model = known.name
        if let version = app.state.firmware,
           version.range(of: #"^[0-9]{1,4}(?:\.[0-9]{1,4}){1,3}\z"#, options: .regularExpression) != nil {
            firmware = version
        }
    }

    mutating func record(_ control: LocalControl, _ values: [LocalValue], _ status: String) {
        let keys: [String]
        switch control {
        case .dual: keys = ["multipoint"]
        case .equalizer: keys = ["eq"]
        case .game, .gameHD: keys = ["game"]
        case .spatial: keys = ["spatial"]
        case .listening:
            keys = values.compactMap { value in
                guard case .mode(let mode) = value, [.anc, .transparency, .off].contains(mode.group) else { return nil }
                return mode.group.rawValue
            }
        default: return
        }
        for key in keys {
            // A second pair may reuse a mode that already passed. Stopping
            // before verifying that pair must not discard the earlier result.
            if status == "skipped" && results[key] != nil { continue }
            if status == "stopped" && results[key] == "passed" { continue }
            results[key] = status
        }
    }
}
