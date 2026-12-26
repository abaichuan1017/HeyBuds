// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsKit
import HeyBudsBluetooth
import HeyBudsProtocol

private extension LocalProfile {
    func verifiedTitle(_ key: LocalControl) -> String? {
        guard let values = verified[key], !values.isEmpty else { return nil }
        return key == .listening ? values.map(\.title).sorted().joined(separator: " · ") : key.title
    }
}

struct SavedControls: View {
    let profile: LocalProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(L("已保存到本机", "Saved on this Mac"), systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(.green)
            let controls = profile.service.controls.compactMap(profile.verifiedTitle)
            Text(([L("连接与状态", "Connection & status")] + controls).joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct LocalSetupView: View {
    let flow: SetupFlow
    let device: DeviceCandidate
    let checkNoise: () -> Void
    private var app: AppModel { flow.app }
    @ViewState private var dualRestore: (session: UUID, original: Bool)?
    @ViewState private var removing = false
    @ViewState private var replacing = false
    @ViewState private var details = false
    @ViewState private var selectedMode: NoiseMode?
    private var recording: NoiseMode? {
        guard let proposed = flow.proposedMode else { return nil }
        if let selectedMode, flow.recordingModes.contains(selectedMode) { return selectedMode }
        return proposed
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: EarbudIcon.pair).font(.system(size: 24))
                VStack(alignment: .leading, spacing: 4) {
                    Text(flow.current?.name ?? device.name).font(.headline).lineLimit(1)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if flow.busy { ProgressView().controlSize(.small) }
                if flow.saved != nil {
                    Button(L("移除…", "Remove…")) { removing = true }
                        .disabled(flow.busy || flow.link?.awaitingRestore == true)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if flow.current != nil, !flow.busy, flow.link?.awaitingRestore != true, dualRestore == nil {
                        ForEach(app.pendingRestorations) { control in
                            VStack(alignment:.leading,spacing:8) {
                                Label(control.title,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                                Text(L("请检查耳机是否已恢复原设置。确认只会移除提醒。",
                                       "Check that the original setting is restored. Confirming only clears this reminder."))
                                Button(L("已确认恢复","Confirm restored")) {
                                    app.acknowledgeRecovery(control,device:device)
                                }
                            }.card()
                        }
                    }
                    if let link = flow.link {
                        readings(link)
                        if link.needsReview {
                            Text(L("设备信息已变化，旧开关已停用，请重新验证。","Device information changed. Verify the controls again."))
                                .foregroundStyle(.orange)
                        }
                        if flow.completed {
                            Text(L("已完成所选项目。也可以继续添加其他功能。","Selected steps finished. You can add other controls at any time."))
                            Button(L("继续适配","Continue setup")) { flow.choose(flow.choices.first) }
                        } else if let key = flow.active {
                            controlSetup(link, key)
                        } else {
                            Text(L("已读取状态，当前没有可验证的开关。","Status received. No verifiable switches are available."))
                                .foregroundStyle(.secondary)
                        }
                        if flow.saved != link.profile, !link.awaitingRestore {
                            if let existing = flow.saved, !link.profile.includes(existing) {
                                Button(L("替换原适配…","Replace previous setup…")) { replacing = true }.disabled(flow.busy)
                            } else {
                                Button(L("重试保存","Retry save")) { flow.app.checkpoint(device) }.disabled(flow.busy)
                            }
                        }
                    } else { connection }
                    if let error = app.error {
                        Text(error).foregroundStyle(.orange).font(.callout)
                    }
                    if let saved = flow.saved { SavedControls(profile: saved).card() }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                if !flow.completed {
                    Button(L("停止适配", "Stop setup"), action: flow.stop).keyboardShortcut(.cancelAction)
                }
                Spacer()
                if flow.link != nil, !flow.completed, !flow.choices.isEmpty, flow.link?.awaitingRestore != true {
                    Button(skipTitle) { flow.advance() }.disabled(flow.busy)
                }
                if flow.completed || (!flow.busy && flow.choices.isEmpty && app.ready && app.pendingRestorations.isEmpty) {
                    Button(L("完成", "Done"), action: flow.stop).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                }
            }.controlSize(.large)
        }
        .padding(22)
        .animation(reduceMotion ? nil : .smooth(duration: 0.16), value: flow.link?.trial)
        .onChange(of: flow.link?.trial) { _, _ in selectedMode = nil }
        .onChange(of: flow.active) { previous, next in
            selectedMode = nil
            if previous != nil, previous != next, !flow.busy, flow.link?.awaitingRestore != true,
               !flow.completed, previous == flow.selected {
                flow.choose(next)
            }
        }
        .onChange(of: app.sessionID) { _, _ in selectedMode = nil }
        .alert(L("替换原适配？", "Replace previous setup?"), isPresented: $replacing) {
            Button(L("替换", "Replace"), role: .destructive) { app.checkpoint(device, replace: true) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("每台设备保留一套控制协议。替换后，原配置中验证的开关将被移除。",
                   "This will replace the previous protocol and its verified controls for this device."))
        }
        .alert(L("移除本机适配？", "Remove local setup?"), isPresented: $removing) {
            Button(L("移除", "Remove"), role: .destructive) {
                app.removeLocal(device)
                if flow.saved == nil { flow.stop() }
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        }
    }

    private var skipTitle: String {
        if case .passed = flow.link?.trial { return flow.next == nil ? L("结束验证","Finish tests") : L("下一项","Next") }
        return L("跳过此项", "Skip")
    }
    private var subtitle: String {
        if let link = flow.link { return link.service.label + L(" · 连接测试通过", " · Connected") }
        if flow.busy { return L("正在测试连接…", "Testing the connection…") }
        if flow.current == nil { return L("设备已断开", "Disconnected") }
        return app.status
    }

    @ViewBuilder private var connection: some View {
        if flow.busy {
            Label(L("正在检查这副耳机提供的服务和状态。","Checking the services and status reported by these headphones."),
                  systemImage: "antenna.radiowaves.left.and.right").card()
        } else if let current = flow.current {
            if app.ready {
                Label(L("已连接内置型号", "Connected to a supported model"), systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(.green)
                if !app.batteryDisplay.menuText.isEmpty {
                    BatteryRow(display: app.batteryDisplay, threshold: app.lowThreshold).card()
                }
                Text(L("内置功能可以直接在 HeyBuds 使用。","Built-in controls are available in HeyBuds."))
                if let restore = dualRestore {
                    if restore.session == app.sessionID && app.builtInDual == !restore.original {
                        Button(L("恢复双设备连接并核对", "Restore and verify dual connection")) {
                            app.checkDual(from: !restore.original, restoring: true) { _ in dualRestore = nil }
                        }.buttonStyle(.glassProminent).disabled(flow.busy)
                    } else {
                        Text(L("控制状态已变化，请检查并手动恢复双设备连接。", "Controls changed. Manually check and restore dual connection."))
                            .foregroundStyle(.orange)
                    }
                } else if app.pendingRestorations.isEmpty {
                    let groups = Set(app.model?.noiseOptions.map { $0.mode.group } ?? [])
                    if groups.intersection([.off, .anc, .transparency]).count >= 2, app.state.noise != nil,
                       app.session?.canQuery(Command.noise) == true || app.model?.isT500 == true {
                        Button(L("核对听音模式", "Check listening modes"), action: checkNoise).buttonStyle(.glassProminent)
                    }
                    if let current = app.builtInDual {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent(featureLabel("dual"), value: LocalValue.flag(current).title)
                            Text(L("关闭时另一台设备可能断开，恢复后可能需要手动重连。", "Turning this off may disconnect a second device. You may need to reconnect it manually."))
                            Button(current ? L("测试关闭双连", "Test turning dual connection off") : L("测试开启双连", "Test turning dual connection on")) {
                                let session = app.sessionID
                                app.checkDual(from: current, restoring: false) { exact in
                                    if exact { dualRestore = (session, current) }
                                }
                            }
                        }.card()
                    }
                    if app.setupResults.results["multipoint"] == "passed" {
                        Label(L("双设备连接已验证切换和恢复", "Dual connection verified and restored"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            } else {
                Label(L("音频已连接，未读到控制状态", "Audio connected, controls unavailable"), systemImage: "headphones").font(.headline)
                Text(current.localServices.isEmpty ?
                     L("没有找到可验证的控制服务。仍可使用音量和连接提醒，或返回首页单独检查系统电量。",
                       "No supported control service was found. Volume and connection alerts remain available. You can also check system battery levels.") :
                     L("请退出占用连接的耳机 App 后重试，也可以选择其他可用服务。",
                       "Close other apps controlling the headphones and try again, or choose another available service."))
                if app.unlisted(current), current.localServices.count > 1 {
                    ForEach(current.localServices, id: \.self) { service in
                        Button(service.label) { flow.use(service) }
                    }
                }
                Button(L("重新测试", "Try again"), action: flow.retry).buttonStyle(.glassProminent)
            }
        } else {
            Text(L("请重新连接原设备。已完成的适配会保留。", "Reconnect the original headphones. Completed steps are saved."))
            Button(L("蓝牙设置…", "Bluetooth Settings…"), action: app.bluetoothSettings)
        }
    }

    private func readings(_ link: LocalSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { details.toggle() } label: {
                    HStack {
                        Text(L("蓝牙状态", "Bluetooth status")).font(.headline)
                        Image(systemName: details ? "chevron.up" : "chevron.down").font(.caption)
                    }
                }.buttonStyle(.plain)
                Spacer()
                if let routes = flow.current?.localServices, routes.count > 1 {
                    Menu(link.service.label) {
                        ForEach(routes, id: \.self) { service in Button(service.label) { flow.use(service) } }
                    }.fixedSize().disabled(!flow.canCheckOtherServices)
                }
                Button(L("刷新", "Refresh"), action: app.performRefresh).controlSize(.small).disabled(flow.busy)
            }
            if details {
                if !app.batteryDisplay.menuText.isEmpty {
                    BatteryRow(display: app.batteryDisplay, threshold: app.lowThreshold, compact: true)
                }
                ForEach(link.service.controls.filter { link.available.contains($0) }) { key in
                    if let value = key.value(in: app.state) { LabeledContent(key.title, value: value.title) }
                }
                if let codec = app.state.codec { LabeledContent(L("编解码器","Codec"), value: codec) }
                if let firmware = app.state.firmware { LabeledContent(L("固件","Firmware"), value: firmware) }
            } else if let value = flow.active?.value(in: app.state) {
                LabeledContent(L("当前读数", "Current reading"), value: value.title)
            } else { Text(link.reportedFields.joined(separator: " · ")).foregroundStyle(.secondary) }
            if details || flow.choices.isEmpty {
                Button(L("检查其他蓝牙服务","Check other Bluetooth services"), action: flow.retry)
                    .disabled(!flow.canCheckOtherServices)
                    .help(L("检查其他服务时会保留当前配置。","Checking other services keeps your current setup."))
                if let result = flow.scanResult { Text(result).font(.callout) }
            }
        }.card()
    }

    private func controlSetup(_ link: LocalSession, _ key: LocalControl) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L("适配功能", "Set up"), selection: Binding(get: { key }, set: { flow.choose($0) })) {
                ForEach(flow.choices) { item in
                    let checked = item != .listening && flow.saved?.verified[item] != nil
                    Text(item.title + (checked ? " ✓" : "")).tag(item)
                }
            }.disabled(flow.busy || link.awaitingRestore)
            if key == .listening { modeStrip }
            switch link.trial {
            case .idle:
                Text(instruction(key))
                recordButton(key)
            case .first(let item, let value):
                Text(L("已记录「", "Recorded “") + value.title + L("」。请用耳机切到另一种模式，再记录一次。", "”. Select a different mode on the headphones, then record it."))
                HStack {
                    recordButton(item)
                    Button(L("重来", "Restart")) { flow.choose(key) }
                }
            case .test(_, let target, let restore):
                Text(L("这会实际切换耳机。请核对效果，再恢复到「", "This changes your headphones. Verify the effect, then restore “") + restore.title + L("」。", "”."))
                HStack {
                    Button(L("测试切到", "Test ") + target.title) { app.performLearning(.test, device: device) }
                        .buttonStyle(.glassProminent)
                    Button(L("重来", "Restart")) { flow.choose(key) }
                }
            case .restore(let item, let target, _):
                if link.eligible(item) {
                    Text(L("第一次切换已确认。恢复原状态并核对后会自动保存。","First change confirmed. Restore the original setting to verify and save."))
                } else {
                    Text(L("暂时读不到这项设置。请刷新后重试，或在耳机上手动恢复。","This setting is unavailable. Refresh to try again or restore it manually on the headphones."))
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button(L("恢复到", "Restore ") + target.title) { app.performLearning(.test, device: device) }
                        .buttonStyle(.glassProminent).disabled(!link.eligible(item))
                    Button(L("已手动恢复，重来", "Restored manually")) { app.didRestoreManually() }
                }
            case .passed(let item):
                let verified = link.profile.verifiedTitle(item) ?? item.title
                Label(L("已验证切换和恢复 · ", "Tested and restored · ") + verified, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if item.feature == nil {
                    let addTransparency = item == .listening && link.profile.verified[item]?.contains(.mode(.transparency)) != true
                    Button(addTransparency ? L("继续添加通透", "Add transparency") : L("添加其他模式", "Add another mode")) {
                        flow.choose(key)
                    }
                }
            }
        }.disabled(flow.busy).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func recordButton(_ key: LocalControl) -> some View {
        let target = recording
        let title = target.map { L("记录", "Record ") + noiseLabel($0) } ??
            (key.feature == nil ? L("记录当前模式", "Record current mode") : L("读取开关", "Read switch"))
        Button(title) { app.performLearning(.capture(key, expectedMode: target), device: device) }
            .buttonStyle(.glassProminent)
    }

    private var modeStrip: some View {
        HStack(spacing: 8) {
            ForEach(flow.recordingModes, id: \.self) { mode in
                let selected = (recording ?? app.state.noise?.group) == mode
                let verified = flow.saved?.verified[.listening]?.contains { value in
                    guard case .mode(let saved) = value else { return false }
                    return saved.group == mode
                } == true
                let content = VStack(spacing: 6) {
                    Image(systemName: noiseSymbol(mode)).font(.title2)
                        .foregroundStyle(selected ? Color.white : .primary).frame(width: 44, height: 44)
                        .modifier(ListeningSurface(selected: selected, shape: Circle()))
                    Text(noiseLabel(mode) + (verified ? " ✓" : "")).font(.callout)
                }.frame(maxWidth: .infinity).contentShape(Rectangle()).accessibilityElement(children: .combine)
                if recording != nil {
                    Button { selectedMode = mode } label: { content }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(L("选择要记录的模式，不会切换耳机。", "Select a mode to record without changing the headphones."))
                } else {
                    content.accessibilityValue(selected ? L("当前模式", "Current mode") : "")
                }
            }
        }
    }

    private func instruction(_ key: LocalControl) -> String {
        switch key {
        case .listening:
            return L("先在耳机上切换模式，再在上方选中相同模式并记录。任选两种支持的模式，验证后可继续添加。",
                     "Set a mode on the headphones, select it above, then record it. Verify any two supported modes first. You can add more later.")
        case .dual:
            return L("双设备连接可跳过。关闭时另一台设备可能断开，恢复开关后可能需要手动重连。",
                     "Dual connection is optional. Turning it off may disconnect a second device. You may need to reconnect it manually.")
        case .mute:
            return L("先暂停播放。测试会切换耳机输出静音，再恢复原状态。", "Pause playback before testing mute and restoring it.")
        default:
            return key.feature == nil ? L("记录两种不同的模式，再测试切换和恢复。", "Record two different modes, then test and restore them.") :
                L("先读取当前开关，再测试切换和恢复。", "Read the current setting before testing and restoring it.")
        }
    }
}
