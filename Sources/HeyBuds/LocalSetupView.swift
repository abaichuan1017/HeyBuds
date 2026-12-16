// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

extension LocalControl {
    var title: String {
        switch self {
        case .listening: L("降噪与通透", "Noise control")
        case .equalizer: L("均衡器", "Equalizer")
        case .spatial: L("空间音频", "Spatial audio")
        default: featureLabel(feature?.key ?? rawValue)
        }
    }
}

extension LocalValue {
    var title: String {
        switch self {
        case .mode(let mode): mode.group == .anc && mode != .anc ? noiseLabel(mode) + L("降噪", " ANC") : noiseLabel(mode)
        case .flag(let on): on ? L("开启", "On") : L("关闭", "Off")
        case .preset(let id): L("预设 ", "Preset ") + String(id)
        case .scene(let id): spatialLabel(id)
        }
    }
}

/// Feedback uses fixed semantic labels. No Bluetooth names, addresses, raw
/// responses, firmware strings, saved keys or personal EQ names are included.
struct LocalReport: Equatable {
    let lines: [String]
    @MainActor init(device: DeviceCandidate, session: LocalSession?, scanned: Bool) {
        let none = L("无", "None")
        func list(_ names: [String]) -> String { names.isEmpty ? none : names.joined(separator: ", ") }
        var result = [L("已识别的服务", "Recognized services") + " · " + list(device.localServices.map(\.label))]
        let audio = ["A2DP", "HFP", "HSP", "AVRCP"].filter(device.audioServices.contains)
        if !audio.isEmpty { result.append(L("音频服务", "Audio services") + " · " + list(audio)) }
        let families = device.advertisedControlFamilies.map(\.rawValue).sorted()
        if !families.isEmpty { result.append(L("广播的服务类别", "Advertised families") + " · " + list(families)) }
        if let session {
            result.append(L("当前协议", "Active protocol") + " · " + session.service.label)
            let status = session.reportedFields
            result.append(L("已读取", "Read") + " · " + list(status))
            let verified = session.service.controls.compactMap { key -> String? in
                guard let values = session.profile.verified[key] else { return nil }
                return key.title + " (" + list(values.map(\.title).sorted()) + ")"
            }
            result.append(L("双向验证通过", "Verified both ways") + " · " + list(verified))
        } else {
            result.append(scanned ? L("未建立可读的控制连接。", "No readable control session.") :
                            L("尚未完成服务检测。", "Service check incomplete."))
        }
        lines = result
    }
}

extension LocalSession {
    var reportedFields: [String] {
        var result = [String]()
        if !state.batteries.isEmpty { result.append(L("电量", "Battery")) }
        if !state.placement.isEmpty { result.append(L("佩戴", "Wear status")) }
        if state.codec != nil { result.append(L("编解码器", "Codec")) }
        if state.firmware != nil { result.append(L("固件", "Firmware")) }
        if state.noise != nil { result.append(LocalControl.listening.title) }
        result += service.controls.filter { $0 != .listening && available.contains($0) }.map(\.title)
        return result
    }
}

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
    let app: AppModel
    let session: LocalSession
    let includeVerified: Bool

    var body: some View {
        let state = app.state
        if let mode = state.noise, includeVerified || app.model?.noiseOptions.contains(where: { $0.mode == mode }) != true {
            StatusLine(LocalControl.listening.title, value: LocalValue.mode(mode).title)
        }
        ForEach(session.service.controls.filter { $0 != .listening && session.available.contains($0) }) { key in
            if let value = key.value(in: state),
               includeVerified || !session.isEnabled(key) {
                StatusLine(key.title, value: value.title)
            }
        }
    }
}

struct LocalSetupView: View {
    let app: AppModel
    let device: DeviceCandidate
    let close: () -> Void
    @ViewState private var scanning = false
    @ViewState private var scanned = false
    @ViewState private var scanFinished = false
    @ViewState private var selected: LocalControl?
    @ViewState private var sharing: LocalReport?
    @ViewState private var removing = false
    @ViewState private var saved = false
    @ViewState private var details = false
    @ViewState private var discard = false
    @ViewState private var checkedMore = false
    @ViewState private var replace = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: DeviceCandidate? {
        guard app.matchesForLearning(device) else { return nil }
        return app.candidate
    }
    private var link: LocalSession? { current != nil && app.ready ? app.localSession : nil }
    private var busy: Bool { scanning || app.connecting || app.operationBusy || link?.busy == true }
    private var existing: LocalProfile? { app.localProfiles.saved(for: device) }
    private var needsRestore: Bool { link?.awaitingRestore == true }
    private var choices: [LocalControl] {
        guard let link else { return [] }
        return link.service.controls.filter { link.eligible($0) }
    }

    var body: some View {
        Group {
            if let sharing {
                DeviceFeedbackView(outcome: .controls(sharing), back: { self.sharing = nil })
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Image(systemName: "headphones").font(.title2).foregroundStyle(.tint)
                            .frame(width: 38, height: 38).background(.tint.opacity(0.1), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name).font(.headline).lineLimit(1)
                            Text(subtitle).foregroundStyle(.secondary).font(.callout)
                        }
                        Spacer()
                        if busy { ProgressView().controlSize(.small) }
                        if existing != nil {
                            Button(L("移除…", "Remove…")) { removing = true }.disabled(busy)
                        }
                    }
                    if let link {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                readings(link)
                                if saved, existing == link.profile {
                                    Label(L("已保存在本机，重连后自动核对。", "Saved locally. Rechecked on reconnect."), systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Button(L("继续适配", "Continue setup")) { saved = false }
                                } else if !choices.isEmpty { controlSetup(link) }
                                else {
                                    Text(link.service == .fastPair ?
                                         L("Fast Pair 可读取状态，切换降噪还需要厂商支持的认证。", "Fast Pair reports status. Changing ANC requires authentication.") :
                                         L("已获取状态，耳机未提供可验证的开关。", "Status received. No verifiable controls were reported."))
                                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    Button(L("检查其他蓝牙服务", "Check other Bluetooth services")) { scanning = true }
                                        .disabled(busy)
                                    if checkedMore {
                                        Text((current?.localServices.count ?? 0) > 1 ?
                                            L("可在蓝牙状态右侧的菜单切换服务。", "Use the Bluetooth status menu to try a different service.") :
                                            L("未发现其他可用服务。", "No other supported services found.")).font(.callout).foregroundStyle(.secondary)
                                    }
                                }
                                if let error = app.error {
                                    if case .first = link.trial {
                                        Text(L("还没读到不同的模式。请在耳机上切换，再记录一次。", "No different mode was read. Switch on the headset, then record again."))
                                            .font(.callout).foregroundStyle(.orange)
                                    } else { Text(error).font(.callout).foregroundStyle(.orange) }
                                }
                                if link.needsReview {
                                    Text(L("设备信息已变化，旧开关已停用，请重新验证。", "Device information changed. Verify the controls again."))
                                        .foregroundStyle(.orange)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.scrollBounceBehavior(.basedOnSize)
                    } else {
                        introduction
                    }
                    Divider()
                    HStack {
                        Button(L("完成", "Done")) {
                            if needsRestore || (link?.profile.verified.isEmpty == false && link?.profile != existing) { discard = true }
                            else { close() }
                        }.keyboardShortcut(.cancelAction).disabled(app.operationBusy)
                        Button(L("反馈…", "Feedback…")) {
                            sharing = LocalReport(device: current ?? device, session: link, scanned: scanned)
                        }.disabled(busy)
                        Spacer()
                        if let link {
                            Button(link.profile.verified.isEmpty ? L("仅保存状态", "Save status only") : L("保存到本机", "Save locally")) {
                                if let existing, existing.service != link.service { replace = true }
                                else { save(link) }
                            }.buttonStyle(.glassProminent).disabled(busy || needsRestore || existing == link.profile)
                        } else if current != nil {
                            Button(scanned ? L("重新检测", "Try again") : L("开始适配", "Start setup")) { scanning = true }
                                .buttonStyle(.glassProminent).disabled(busy)
                        }
                    }.controlSize(.large)
                }
                .padding(20)
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: link?.trial)
            }
        }
        .task(id: scanning) {
            guard scanning else { return }
            defer { scanning = false }
            let cached = current?.localServices ?? []
            let checkingMore = link != nil
            if scanned || checkingMore || !cached.contains(where: { $0.family != nil }) {
                scanFinished = await app.findLocalServices(device)
            }
            guard !Task.isCancelled, let current else { return }
            scanned = true
            if checkingMore { checkedMore = true; return }
            if let service = app.applicableProfile(current)?.service ?? current.localServices.first {
                start(service)
            }
        }
        .onDisappear { app.finishLearning(device) }
        .alert(L("替换这副耳机的适配？", "Replace this device’s profile?"), isPresented: $replace) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("替换", "Replace"), role: .destructive) { if let link { save(link) } }
        } message: {
            Text(L("每台设备保留一套控制协议。之前协议下验证的开关会被移除。", "Only one protocol is saved per device. This removes controls verified under the previous protocol."))
        }
        .alert(needsRestore ? L("还没恢复耳机设置", "Headphones not restored") : L("放弃未保存的适配？", "Discard unsaved controls?"), isPresented: $discard) {
            Button(L("返回", "Go back"), role: .cancel) {}
            Button(L("退出适配", "Exit setup"), role: .destructive, action: close)
        } message: {
            Text(needsRestore ? L("退出会保留耳机当前的设置。请先恢复，或稍后手动切换回来。", "Exiting keeps the current setting. Restore now or change it back manually.") :
                L("已保存的设置会保留。", "Your saved settings will be kept."))
        }
        .alert(L("移除此耳机的本机功能适配？", "Remove local controls for this device?"), isPresented: $removing) {
            Button(L("移除", "Remove"), role: .destructive) { app.removeLocal(device); close() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func save(_ link: LocalSession) {
        app.saveLocal(device)
        saved = existing == link.profile
    }
    private func start(_ service: LocalService) {
        selected = nil; saved = false; details = false; checkedMore = false
        app.learn(service, for: device)
    }
    private var subtitle: String {
        if let link { return link.service.label + L(" · 蓝牙已连接", " · Bluetooth connected") }
        if current == nil { return L("请连接并选中原耳机", "Connect and select the same headphones") }
        if busy { return L("正在读取蓝牙服务和状态…", "Reading services and status…") }
        return L("蓝牙状态与功能", "Status & controls")
    }
    @ViewBuilder private var introduction: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let current {
                    if !current.audioServices.isEmpty {
                        StatusLine(L("音频服务", "Audio services"), value: current.audioServices.joined(separator: " · "))
                    }
                    if !current.localServices.isEmpty {
                        StatusLine(L("控制服务", "Control services"), value: current.localServices.map(\.label).joined(separator: " · "))
                    }
                    if scanned && !busy {
                        Text(current.localServices.isEmpty && scanFinished ?
                             L("没有找到可用的控制协议", "No supported control protocol found") :
                             L("未能读取控制状态", "Couldn’t read control status")).font(.headline)
                        Text(current.localServices.isEmpty ?
                             L("音频连接可正常使用。可以单独核对系统电量，或反馈型号和服务信息。", "System audio remains available. Check battery levels separately or share your model and services.") :
                             L("请关闭手机上的耳机 App，保持与 Mac 连接后重试。", "Close the phone companion app, stay connected to your Mac, then retry."))
                        if current.localServices.count > 1 {
                            ForEach(current.localServices, id: \.self) { route in
                                Button(L("尝试 ", "Try ") + route.label) { start(route) }
                            }
                        }
                        if let error = app.error { Text(error).font(.callout).foregroundStyle(.secondary) }
                    } else {
                        Label(L("读取耳机状态", "Read device status"), systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                        Text(L("检查这副耳机实际提供的电量、佩戴、降噪和其他功能。检测时不会更改设置。", "Check reported battery, wear state, listening modes and other settings without changing them."))
                        Label(L("逐项启用开关", "Enable controls individually"), systemImage: "switch.2").font(.headline)
                        Text(L("选择想用的功能。按提示切换后，再由 HeyBuds 来回切换一次。两次都收到耳机确认后即可保存。", "Pick a feature. After you switch it, test both directions in HeyBuds. Save once the headphones confirm both changes."))
                    }
                } else {
                    Text(device.controlKey == nil ?
                         L("未找到配对记录。请在蓝牙设置中连接耳机，再重新打开适配。", "No paired device record. Connect in Bluetooth Settings, then reopen setup.") :
                         L("设备已断开或当前选择已变化。请选中原设备再试。", "Disconnected or selection changed. Select the original device and retry."))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func readings(_ link: LocalSession) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                if choices.isEmpty { Text(L("蓝牙状态", "Bluetooth status")).font(.headline) }
                else {
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { details.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(L("蓝牙状态", "Bluetooth status")).font(.headline)
                            Image(systemName: details ? "chevron.up" : "chevron.down").font(.caption)
                        }
                    }.buttonStyle(.plain)
                }
                Spacer()
                if let routes = current?.localServices, routes.count > 1 {
                    Menu(link.service.label) {
                        ForEach(routes, id: \.self) { service in Button(service.label) { start(service) } }
                    }.fixedSize().disabled(busy || needsRestore)
                }
                Button(L("刷新", "Refresh"), action: app.performRefresh).controlSize(.small).disabled(busy)
            }
            if !app.state.batteries.isEmpty || !app.state.placement.isEmpty {
                ForEach(app.batteryDisplay.items) { item in
                    if item.reading != nil || item.placement != nil {
                        StatusLine(item.id.name, value: [item.placement, item.reading == nil ? nil : item.value].compactMap { $0 }.joined(separator: " · "))
                    }
                }
            }
            if details || choices.isEmpty {
                LocalStatusRows(app: app, session: link, includeVerified: true)
                if let codec = app.state.codec { StatusLine(L("编解码器", "Codec"), value: codec) }
                if let firmware = app.state.firmware { StatusLine(L("固件", "Firmware"), value: firmware).lineLimit(1) }
            } else if let key = selected.flatMap({ choices.contains($0) ? $0 : nil }) ?? choices.first,
                      let value = key.value(in: app.state) {
                StatusLine(key.title, value: value.title)
            }
        }.font(.callout).padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder private func controlSetup(_ link: LocalSession) -> some View {
        if let key = selected.flatMap({ choices.contains($0) ? $0 : nil }) ?? choices.first {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Picker(L("适配功能", "Set up"), selection: Binding(get: { key }, set: { selection in
                        link.resetTrial(); selected = selection; saved = false
                    })) {
                        ForEach(choices) { item in
                            Text(item.title + (link.profile.verified[item] == nil ? "" : " ✓")).tag(item)
                        }
                    }.disabled(busy || needsRestore)
                    Spacer(minLength: 6)
                    let total = key.feature == nil ? 4 : 3
                    let step: Int = switch link.trial {
                    case .idle: 1
                    case .first: 2
                    case .test: total - 1
                    case .restore, .passed: total
                    }
                    Text("\(step) / \(total)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                switch link.trial {
                case .idle:
                    if key == .listening {
                        Text(L("用耳机按键或官方 App 选「关闭」，记录后再选「降噪」。没有关闭档时可以用「通透」。", "Choose Off on the headset or in its app, record it, then switch to ANC. If Off is unavailable, use Transparency."))
                    } else if key.feature == nil {
                        Text(L("请在官方 App 选好一个模式。记录后再切换到另一个想用的模式。", "Choose one mode in the companion app, record it, then select a second mode."))
                    } else {
                        Text(key == .mute ?
                            L("先暂停播放。测试会切换耳机输出静音，再恢复原状态。", "Pause playback first. The test toggles output mute, then restores it.") :
                            L("先读取当前开关，再测试切换和恢复。", "Read the current setting before testing and restoring it."))
                    }
                    Button(key.feature == nil ? L("记录当前模式", "Record current mode") : L("读取开关", "Read switch")) {
                        app.performLearning(.capture(key), device: device)
                    }
                case .first(let item, let value):
                    Text(L("已记录「", "Recorded “") + value.title + L("」。请手动切换到另一个模式，再点记录。", "”. Switch to another mode, then record it."))
                    HStack {
                        Button(L("记录第二个模式", "Record second mode")) { app.performLearning(.capture(item), device: device) }
                        Button(L("重来", "Restart")) { link.resetTrial() }
                    }
                case .test(_, let target, let restore):
                    Text(L("下一步会实际切换耳机。测试后请再点一次，恢复到「", "This changes your headphones. Then restore “") + restore.title + L("」。", "”."))
                    HStack {
                        Button(L("测试切到", "Test ") + target.title) { app.performLearning(.test, device: device) }
                        Button(L("重来", "Restart")) { link.resetTrial() }
                    }
                case .restore(_, let target, _):
                    Text(L("第一次切换已确认。恢复原状态后才能启用。", "First change confirmed. Restore the original setting to finish."))
                    HStack {
                        Button(L("恢复到", "Restore ") + target.title) { app.performLearning(.test, device: device) }
                        Button(L("已手动恢复，重来", "Restored manually")) { link.resetTrial() }
                    }
                case .passed(let item):
                    Label(item.title + L("已双向验证。", " verified both ways."), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button(L("继续适配", "Set up another option")) { link.resetTrial() }
                }
            }.disabled(busy).fixedSize(horizontal: false, vertical: true)
        }
    }
}
