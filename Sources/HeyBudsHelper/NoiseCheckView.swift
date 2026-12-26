// SPDX-License-Identifier: GPL-3.0-or-later
import HeyBudsKit
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

struct NoiseCheckView: View {
    let app: AppModel
    let device: DeviceCandidate
    let close: () -> Void
    @ViewState private var check: NoiseCheck
    @ViewState private var sharing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(app: AppModel, device: DeviceCandidate, close: @escaping () -> Void) {
        self.app = app
        self.device = device
        self.close = close
        _check = ViewState(initialValue: NoiseCheck(device: device, app: app))
    }

    var body: some View {
        if sharing {
            DeviceFeedbackView(outcome: .noise(check.report), back: { sharing = false })
        } else {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "waveform").font(.title2.weight(.medium))
                        .foregroundStyle(.tint).frame(width: 42, height: 42)
                        .background(.tint.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(L("降噪开关", "Noise cancellation")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if check.canRefresh && !app.operationBusy {
                        Button(L("刷新状态", "Refresh")) { app.performRefresh() }.controlSize(.small)
                    } else if check.current && app.operationBusy {
                        ProgressView().controlSize(.small)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { index in
                        Capsule().fill(index <= progress ? Color.accentColor : Color.secondary.opacity(0.18))
                            .frame(height: 4)
                    }
                }.accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(instruction.0).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Text(instruction.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text(L("HeyBuds 当前读数", "Current reading"))
                            Spacer()
                            if let reading = check.reading {
                                Label(noiseLabel(reading.group), systemImage: noiseSymbol(reading.group))
                                    .foregroundStyle(.tint).fontWeight(.medium)
                            } else {
                                Text(L("未读到", "Unavailable")).foregroundStyle(.secondary)
                            }
                        }.padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                        if check.current && (check.report.stage == .manualOff || check.report.stage == .manualOn) {
                            Text(device.systemAudioOnly
                                 ? L("仅连接了系统音频。可以记录实际模式并反馈，HeyBuds 不会尝试发送指令。",
                                     "Only system audio is connected. You can report the modes you hear. No commands will be sent.")
                                 : L("等读数更新后再确认。没有对应模式可直接反馈。", "Wait for the reading to update. If a mode is missing, send feedback instead."))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.scrollBounceBehavior(.basedOnSize)
                Divider()
                HStack {
                    Button(L("停止适配", "Stop setup"), action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(L("反馈…", "Feedback…")) { sharing = true }.disabled(app.operationBusy)
                    action
                }.controlSize(.large)
            }
            .padding(22)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: check.report.stage)
        }
    }

    private var progress: Int {
        switch check.report.stage {
        case .manualOff: return 1
        case .manualOn, .unmatched, .readOnly: return 2
        case .testOff, .failedOff: return 3
        case .testOn, .failedOn, .verified: return 4
        }
    }

    private var instruction: (String, String) {
        guard check.current else {
            return (L("连接已变化", "Connection changed"),
                    L("请选中原设备，再重新检测。", "Select the original device and start a new check."))
        }
        switch check.report.stage {
        case .manualOff:
            return (L("先关闭降噪", "Turn ANC off first"),
                    L("用耳机按键或官方 App 切到「关闭」，不要选「通透」。请保持与 Mac 连接。",
                      "Use the headset or companion app to select Off, not Transparency. Stay connected to your Mac."))
        case .manualOn:
            return (L("再开启降噪", "Now turn ANC on"),
                    L("用同一种方式切到「降噪」。如有多个档位，请选择常用的固定档位。", "Select ANC on the same device. If there are several levels, choose your usual fixed level."))
        case .unmatched:
            return (L("未读到对应的模式变化", "Couldn’t verify the change"),
                    L("可尝试恢复出厂蓝牙名后重新连接，或反馈型号和两次读数。未发送测试指令。",
                      "Try reconnecting under the factory Bluetooth name, or share the model and both observations. No test commands were sent."))
        case .readOnly:
            return (L("已读到变化，暂不能控制", "Modes detected, controls unavailable"),
                    L("尚未确认此型号的控制方式。欢迎反馈读数，帮助适配开关。", "This model has no verified write path. Share your readings to help add support."))
        case .testOff, .testOn:
            if check.testTarget == nil && !app.operationBusy {
                return (L("模式或控制条件已变化", "Mode or controls changed"),
                        L("请重新核对两种模式。", "Check both modes again."))
            }
            return (check.report.stage == .testOff ? L("用 HeyBuds 关闭降噪", "Turn ANC off in HeyBuds") : L("用 HeyBuds 开启降噪", "Turn ANC on in HeyBuds"),
                    L("点击后会实际切换耳机模式，请留意周围环境。每次切换都要等耳机回报确认。",
                      "The button changes the actual listening mode. Stay aware of your surroundings and wait for the headset to confirm."))
        case .failedOff, .failedOn:
            return (L("耳机未确认切换", "Switch not confirmed"),
                    L("请核对实际模式。可重试或反馈结果。", "Check the actual mode, then retry or share the result."))
        case .verified:
            return (L("降噪开关验证通过", "ANC switch verified"),
                    L("耳机已分别回报关闭和开启成功。以后可在主面板切换降噪。", "The headset confirmed Off and ANC on. Use the main panel to switch modes."))
        }
    }

    @ViewBuilder private var action: some View {
        if check.current && (check.report.stage == .manualOff || check.report.stage == .manualOn) {
            Button(check.report.stage == .manualOff ? L("已切到关闭", "Off selected") : L("已切到降噪", "ANC selected")) {
                check.recordManualMode()
            }.buttonStyle(.glassProminent).disabled(app.operationBusy)
        } else if check.testTarget != nil || (app.operationBusy && [.testOff, .testOn].contains(check.report.stage)) {
            Button(check.report.stage == .testOff ? L("测试关闭", "Test off") : L("测试开启", "Test on")) {
                check.test()
            }.buttonStyle(.glassProminent).disabled(app.operationBusy)
        } else if check.report.stage != .verified {
            Button(L("重新检测", "Retry")) {
                check = NoiseCheck(device: device, app: app)
            }.disabled(app.operationBusy || app.candidate?.id != device.id || !app.bluetoothConnected)
        }
    }
}
