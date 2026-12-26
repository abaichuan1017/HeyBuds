// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsBluetooth

@MainActor public struct SpeakerSetupView: View {
    private enum Path { case audio, edifier, lumina }
    private let approvedVersion: String
    private let onBusy: (Bool) -> Void
    private let onFinish: (String, [String: String]) -> Void

    @StateObject private var edifier = EdifierModel()
    @StateObject private var lumina = LuminaModel()
    @ViewState private var path: Path?
    @ViewState private var lease: SpeakerLease?
    @ViewState private var route: BluetoothAudioRoute?
    @ViewState private var output = ""
    @ViewState private var model: CheckedSpeaker?
    @ViewState private var results: [String: String] = [:]
    @ViewState private var checking = false
    @ViewState private var stopping = false
    @ViewState private var message = ""
    @ViewState private var saveFailed = false
    @ViewState private var completed = false

    public init(approvedVersion: String, onBusy: @escaping (Bool) -> Void,
                onFinish: @escaping (String, [String: String]) -> Void) {
        self.approvedVersion = approvedVersion
        self.onBusy = onBusy
        self.onFinish = onFinish
    }

    private var permitted: Bool {
        approvedVersion == SetupProduct.heyspeaker.version &&
        NSRunningApplication.runningApplications(withBundleIdentifier: "local.heyspeaker.app").isEmpty
    }

    public var body: some View {
        ScrollView { content.padding(22) }.scrollBounceBehavior(.basedOnSize)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("蓝牙音箱适配", "Bluetooth speaker setup"), systemImage: "hifispeaker.2")
                .font(.title2.bold())
            if path == nil {
                Text(L("先退出 HeySpeaker 和手机控制应用。请选择当前 Mac 输出，或通过蓝牙验证音箱控制服务。两种连接分别测试。",
                       "Quit HeySpeaker and phone controllers. Test the Mac output and the speaker’s Bluetooth controls separately."))
                Button(L("检查当前蓝牙输出与音量", "Check current Bluetooth output and volume")) { begin(.audio) }
                Button("EDIFIER M60 / M90") { begin(.edifier) }
                Button("Klipsch ProMedia Lumina 2.1 · 1.0.1") { begin(.lumina) }
            } else if let model {
                Label(model == .audio ? output : model.rawValue, systemImage: "checkmark.circle.fill").font(.headline)
                Text(L("连接通过。请暂停播放，测试期间不要手动调整。测试会短暂改变设置，随后回读并恢复。",
                       "Connected. Pause playback and avoid other controls. Tests briefly change settings, read them back and restore them."))
                ForEach(model.features, id: \.self) { key in
                    row(key)
                }
                if results.values.contains("restoreFailed") {
                    Text(L("无法确认已恢复。请立即检查音箱或 Mac 上的设置。此项未通过。",
                           "Restoration unconfirmed. Check the speaker or Mac now. This test did not pass."))
                        .foregroundStyle(.orange).bold()
                }
            } else {
                discovery
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            if path != nil {
                HStack {
                    if checking { ProgressView().controlSize(.small) }
                    Spacer()
                    if saveFailed {
                        Button(L("重试保存", "Retry saving")) { finish() }
                        Button(L("放弃保存并返回", "Discard and return")) { release(); path = nil; saveFailed = false }
                    } else {
                        Button(stopping ? L("正在结束…", "Stopping…") :
                                (model != nil && !checking ? L("完成并保存", "Finish and save") : L("停止并保存", "Stop and save"))) {
                            if checking { stopping = true } else { finish() }
                        }.disabled(stopping || completed)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear {
            if path != nil && !completed && !saveFailed {
                if checking { stopping = true } else { finish() }
            }
        }
    }

    private var ambiguousMessage: String {
        L("无法区分同名音箱。请断开或关闭其他同名设备，再重新测试。",
          "Cannot distinguish speakers with the same name. Disconnect or turn off the others and test again.")
    }

    @ViewBuilder private var discovery: some View {
        if path == .edifier {
            Text(edifier.status)
            if edifier.scanComplete {
                if edifier.candidates.contains(where: { !edifier.selectable($0) }) {
                    Text(ambiguousMessage).foregroundStyle(.orange)
                }
                ForEach(edifier.candidates) { candidate in
                    Button("\(candidate.name) · \(candidate.signal) dBm") { connect { edifier.connect(candidate) } }
                        .disabled(!edifier.selectable(candidate))
                }
            }
        } else if path == .lumina {
            if lumina.phase == .scanning {
                Text(L("正在查找附近的音箱…", "Looking for speakers nearby…"))
            } else if lumina.phase == .selection {
                Text(L("请选择附近的 Lumina 音箱。", "Select a nearby Lumina speaker."))
                if lumina.candidates.contains(where: { !lumina.selectable($0) }) {
                    Text(ambiguousMessage).foregroundStyle(.orange)
                }
                ForEach(lumina.candidates) { candidate in
                    Button("\(candidate.name) · \(candidate.signal) dBm") { connect { lumina.connect(candidate) } }
                        .disabled(!lumina.selectable(candidate))
                }
            } else if !lumina.message.isEmpty { Text(lumina.message) }
        }
    }

    private func row(_ key: String) -> some View {
        let title = ["input": L("输入源", "Input"), "lighting": L("灯光", "Lighting"), "volume": L("音量", "Volume")][key]!
        let detail = ["input": L("切换可能中断播放或播放其他来源。", "Switching can interrupt audio or play another source."),
                      "lighting": L("短暂改变背光计时或灯效。", "Briefly change backlight timing or effect."),
                      "volume": L("短暂降低约 6%。低于 10% 时不测试。", "Briefly lower by about 6 points. Requires at least 10%.")][key]!
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).bold()
                Spacer()
                if let result = results[key] {
                    Text(["passed": L("已验证并恢复", "Verified and restored"), "failed": L("未通过", "Failed"),
                          "restoreFailed": L("恢复未确认", "Check restoration"), "skipped": L("已跳过", "Skipped"),
                          "stopped": L("已停止", "Stopped")][result] ?? result)
                } else {
                    if current(key)?.trial != nil {
                        Button(L("测试", "Test")) { check(key) }
                    } else {
                        Text(L("缺少可恢复的设置", "No reversible setting")).foregroundStyle(.secondary)
                    }
                    Button(L("跳过", "Skip")) { results[key] = "skipped" }
                }
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }.disabled(checking || saveFailed || results.values.contains("restoreFailed"))
    }

    private func begin(_ selection: Path) {
        guard path == nil, permitted, let acquired = SpeakerLease() else {
            message = L("请退出 HeySpeaker，核对正式版后重试。", "Quit HeySpeaker and verify the stable release before retrying.")
            return
        }
        lease = acquired
        path = selection
        model = nil
        results = [:]
        message = ""
        stopping = false
        onBusy(true)
        switch selection {
        case .edifier: edifier.scan()
        case .lumina: lumina.scan()
        case .audio:
            checking = true
            Task {
                switch await SpeakerCheck.currentAudio() {
                case let .selected(binding, name):
                    route = binding
                    output = name
                    connected(.audio)
                case .ambiguous:
                    message = ambiguousMessage
                    results["connection"] = "failed"
                case .missing:
                    message = L("请先将蓝牙音箱设为 Mac 默认输出。", "Set a Bluetooth speaker as the Mac default output first.")
                    results["connection"] = "failed"
                }
                checking = false
                if stopping { finish() }
            }
        }
    }

    private func connected(_ verified: CheckedSpeaker) {
        model = verified
        results["connection"] = "passed"
        message = ""
    }

    private func connect(_ start: () -> Bool) {
        guard !checking, !stopping, !saveFailed, lease != nil, permitted, start() else { return }
        checking = true
        message = L("正在验证控制服务和当前设置…", "Verifying controls and current settings…")
        Task {
            while !stopping {
                if path == .edifier {
                    guard edifier.active else { break }
                    if let session = edifier.session, session.input != nil, !session.busy {
                        connected(session.profile == .m60 ? .m60 : .m90)
                        break
                    }
                } else {
                    guard lumina.phase != .idle else { break }
                    if lumina.phase == .ready, lumina.status != nil {
                        connected(.lumina)
                        break
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            checking = false
            if stopping { finish() }
            else if model == nil { results["connection"] = "failed"; message = "" }
        }
    }

    private func current(_ key: String) -> SpeakerValue? {
        switch path {
        case .audio:
            guard key == "volume", let route, let level = SystemAudio.level(route), level.writable else { return nil }
            return .volume(level.value)
        case .edifier:
            guard let session = edifier.session, !session.busy else { return nil }
            if key == "lighting", let light = session.light { return .edifier(.backlight(light)) }
            if key == "input", let input = session.input { return .edifier(.input(input)) }
        case .lumina:
            guard lumina.phase == .ready, let snapshot = lumina.status else { return nil }
            if key == "input" { return .source(snapshot.input) }
            if key == "lighting" { return .lighting(snapshot.mode, snapshot.color) }
        case nil: break
        }
        return nil
    }

    private func exchange(_ key: String, value: SpeakerValue? = nil, restoring: Bool = false) async -> SpeakerCheck.Exchange {
        guard lease != nil, restoring || (!stopping && permitted) else { return .blocked }
        switch path {
        case .audio:
            guard let route else { return .blocked }
            if case let .volume(level) = value {
                guard SpeakerCheck.sendVolume(level, to: route, restoring: restoring,
                                              mayStart: { !stopping && permitted && self.route == route })
                else { return .blocked }
                try? await Task.sleep(for: .milliseconds(450))
            } else {
                guard case let .selected(live, _) = await SpeakerCheck.currentAudio(), live == route else { return .blocked }
            }
        case .edifier:
            if case let .edifier(setting) = value { edifier.change(setting, restoring: restoring) }
            else { edifier.refresh() }
            guard edifier.session?.busy == true else { return .blocked }
            while edifier.session?.busy == true { try? await Task.sleep(for: .milliseconds(80)) }
        case .lumina:
            if let value {
                guard let action = value.luminaAction else { return .blocked }
                lumina.send(action, restoring: restoring)
            } else { lumina.send() }
            guard lumina.phase == .busy else { return .blocked }
            while lumina.phase == .busy { try? await Task.sleep(for: .milliseconds(80)) }
        case nil: return .blocked
        }
        return .sent(current(key))
    }

    private func check(_ key: String) {
        guard !checking, model?.features.contains(key) == true, results[key] == nil,
              !results.values.contains("restoreFailed"), permitted else { return }
        checking = true
        message = L("正在验证切换与恢复。请勿关闭助手。", "Checking the change and restoration. Keep Helper open.")
        Task {
            let result = await SpeakerCheck.run(stopping: { stopping }, read: { await exchange(key).response }) {
                await exchange(key, value: $0, restoring: $1)
            }
            results[key] = result
            message = ""
            checking = false
            if stopping {
                if result == "restoreFailed" { stopping = false } else { finish() }
            }
        }
    }

    private func release() {
        edifier.close()
        lumina.close()
        route = nil
        lease = nil
        onBusy(false)
    }

    private func finish() {
        guard !completed, !checking else { return }
        let verified = model ?? .audio
        if model == nil {
            if results["connection"] == nil { results["connection"] = "stopped" }
        } else {
            for key in verified.features where results[key] == nil { results[key] = "skipped" }
        }
        let record = SpeakerRecord(model: verified, results: results, checked: Date())
        do { try record.save() } catch {
            saveFailed = true
            message = L("无法保存，原有记录已保留。请检查音箱适配历史、可用空间和权限。",
                        "Couldn’t save. Existing records are untouched. Check the speaker history, available space and permissions.")
            return
        }
        completed = true
        release()
        onFinish(record.model.rawValue, record.results)
    }
}
