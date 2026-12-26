// SPDX-License-Identifier: GPL-3.0-or-later
import HeyBudsKit
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

private struct StatusLine: View {
    let title: String
    let value: String
    init(_ title: String, value: String) { self.title = title; self.value = value }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
}

struct LocalStatusRows: View {
    struct Row: Identifiable {
        let id: LocalControl
        let value: LocalValue
    }
    let values: [Row]

    init(app: AppModel, session: LocalSession) {
        let state = app.state
        let options = app.model?.noiseOptions
        let controls = session.service == .fastPair ? [.listening] : session.service.controls
        values = controls.compactMap { key in
            guard let value = key.value(in: state) else { return nil }
            if key == .listening {
                guard options?.contains(where: { $0.mode == state.noise }) != true else { return nil }
            } else if !session.available.contains(key) || session.isEnabled(key) {
                return nil
            }
            return Row(id: key, value: value)
        }
    }

    var body: some View {
        ForEach(values) { row in
            StatusLine(row.id.title, value: row.value.title)
        }
    }
}
