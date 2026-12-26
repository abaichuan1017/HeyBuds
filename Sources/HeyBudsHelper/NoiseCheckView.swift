// SPDX-License-Identifier: GPL-3.0-or-later
import HeyBudsKit
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

/// For a built-in profile both modes must first be selected physically and
/// observed on this connection. The second reading is the exact restore target.
struct NoiseCheckView: View {
    let app: AppModel
    let device: DeviceCandidate
    let back: () -> Void
    let close: () -> Void
    @ViewState private var check: NoiseCheck?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L("核对听音模式", "Check listening modes"), systemImage: "waveform").font(.title2.bold())
            Text(device.name).foregroundStyle(.secondary).lineLimit(1)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let check { steps(check) }
                    else {
                        Text(L("选择两种模式。先用耳机或官方 App 手动切换，助手会核对两次读数。",
                               "Choose a pair. Switch manually on your headphones or in the companion app so Helper can check both readings."))
                        let groups = Set(app.model?.noiseOptions.map { $0.mode.group } ?? [])
                        ForEach([NoiseMode.off, .transparency], id: \.self) { first in
                            ForEach([NoiseMode.anc, .transparency], id: \.self) { second in
                                if first != second && groups.contains(first) && groups.contains(second) {
                                    Button(noiseLabel(first) + "  ↔  " + noiseLabel(second)) {
                                        check = NoiseCheck(device: device, app: app, first: first, second: second)
                                    }.controlSize(.large)
                                }
                            }
                        }
                    }
                    if let error = app.error ?? app.noiseControlHint { Text(error).foregroundStyle(.orange) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button(L("停止适配", "Stop setup"), action: close).keyboardShortcut(.cancelAction)
                Spacer()
                if check?.report.stage == .verified {
                    Button(L("继续核对", "Check another pair")) { check = nil }
                }
                Button(check?.report.stage == .verified ? L("下一项", "Next") : L("返回", "Back"), action: back)
                    .disabled(app.operationBusy || check?.report.stage == .restoreOriginal)
            }.controlSize(.large)
        }.padding(22)
    }

    @ViewBuilder private func steps(_ check: NoiseCheck) -> some View {
        HStack {
            Text(L("当前读数", "Current reading"))
            Spacer()
            Text(check.reading.map { LocalValue.mode($0).title } ?? L("未读到", "Unavailable"))
            if check.canRefresh {
                Button(L("刷新", "Refresh"), action: app.performRefresh).disabled(app.operationBusy)
            }
        }.card()
        if !check.current {
            Text(L("连接已变化，请停止适配并检查耳机设置。", "The connection changed. Stop setup and check your headphones."))
        } else {
            switch check.report.stage {
            case .recordTarget, .recordOriginal:
                let mode = check.report.stage == .recordTarget ? check.first : check.second
                Text(L("请在耳机上切到「", "Use the headphones to select “") + noiseLabel(mode) +
                     L("」，等读数更新后再记录。", "”, then wait for the reading to update."))
                Button(L("记录当前模式", "Record current mode"), action: check.recordManualMode)
                    .buttonStyle(.glassProminent).disabled(app.operationBusy)
            case .testTargetMode, .restoreOriginal:
                let restoring = check.report.stage == .restoreOriginal
                Text(restoring ? L("第一次切换已确认。请恢复设置并核对回读。", "Change confirmed. Restore and verify the previous mode.") :
                        L("测试会切换听音模式。注意周围环境，切换后请恢复原状态。", "This changes your listening mode. Stay aware of your surroundings and restore it after testing."))
                if app.operationBusy { ProgressView().controlSize(.small) }
                else if let target = check.testTarget {
                    Button((restoring ? L("恢复到", "Restore ") : L("测试切到", "Test ")) + LocalValue.mode(target).title,
                           action: check.test).buttonStyle(.glassProminent)
                } else {
                    Text(L("读数或控制条件已变化，请核对并手动恢复原设置。", "The reading or controls changed. Check and manually restore your setting."))
                }
            case .verified:
                Label(L("已验证切换和恢复", "Change and restoration verified"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .readOnly, .unmatched:
                Text(L("未确认两种可写模式，未发送控制指令。", "Couldn’t verify two writable modes. No controls were sent."))
                Button(L("重来", "Restart")) { self.check = nil }
            case .changeFailed, .restoreFailed:
                Text(L("耳机未确认切换。请检查并手动恢复原设置。", "Change unconfirmed. Check and manually restore your setting.")).foregroundStyle(.orange)
            }
        }
    }
}
