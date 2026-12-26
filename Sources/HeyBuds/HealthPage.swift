// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsKit
import HeyBudsBluetooth
import HeyBudsProtocol

struct HealthPage: View {
    let app: AppModel
    private var health: HealthCenter { app.health }
    @ViewState private var clear = false
    @ViewState private var calibrate = false
    @ViewState private var selectedDay = 0
    private var supportsPosture: Bool {
        app.ready && app.session?.postureSettings.isEmpty == false
    }
    @ViewState private var visible = false
    private var readerID: UUID? {
        visible && app.interactive && health.enabled && health.options.posture && supportsPosture ? app.sessionID : nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !health.enabled || app.pausedForSetup || app.candidate == nil {
                note(L("请先选择已连接的耳机。","Select connected headphones to get started."))
            } else {
                Text(app.title).font(.headline).lineLimit(1)
                if health.hasRoute || health.hasHistory { listening }
                if supportsPosture { posture }
                if !supportsPosture && !health.hasRoute && !health.hasHistory {
                    note(L("连接耳机后可查看适用的健康功能。","Connect your headphones to see available features."))
                }
            }
            note(L("数据仅保留在这台 Mac 上，供日常参考。","Data stays on this Mac for personal reference."))
            if health.historyUnavailable {
                Label(L("无法读写听音记录，已保留原数据，暂不保存新记录。可清除所有耳机的听音记录后重新开始。",
                        "Listening history is unavailable. Existing data is preserved and new activity isn’t being saved. Clear history for all headphones to start over."),
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Button(L("清除所有耳机的听音记录…","Clear listening history for all headphones…")) { clear = true }
                .buttonStyle(.link).font(.caption)
                .alert(L("清除所有听音记录？","Clear all listening history?"), isPresented: $clear) {
                    Button(L("取消","Cancel"), role: .cancel) {}
                    Button(L("清除","Clear"), role: .destructive) { health.clearHistory() }
                }
        }
        .toggleStyle(.switch).controlSize(.small)
        .onChange(of: readerID, initial: true) { _, id in
            health.endPosture()
            calibrate = false
            selectedDay = 0
            guard let id, let device = app.session else { return }
            Task {
                guard readerID == id, app.session === device else { return }
                await health.beginPosture(device)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; health.endPosture() }
    }
    private func option<T>(_ path: WritableKeyPath<HealthOptions, T>) -> Binding<T> {
        Binding(get: { health.options[keyPath: path] }, set: { value in health.update { $0[keyPath: path] = value } })
    }
    private func alertOption(_ path: WritableKeyPath<HealthOptions, Bool>) -> Binding<Bool> {
        Binding(get: { health.options[keyPath: path] }, set: { value in
            Task { await health.setAlert(path, enabled: value) }
        })
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60
        if h > 0 { return L("\(h) 小时 \(m) 分","\(h) h \(m) min") }
        if seconds > 0 && m == 0 { return L("不足 1 分钟","< 1 min") }
        return L("\(m) 分钟","\(m) min")
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer(minLength: 0)
            control()
        }.frame(minHeight: 24)
    }
    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        row(title) { Toggle(title, isOn: isOn).labelsHidden().fixedSize() }
    }
    private var listening: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggle(L("听音统计","Listening activity"), isOn: option(\.listening))
            if health.options.listening || health.hasHistory {
                TimelineView(.animation(minimumInterval: 60, paused: !app.interactive || health.listeningSince == nil)) { context in
                    let totals = health.totals(through: context.date)
                    let today = totals[Calendar.current.startOfDay(for: context.date)]
                    HStack(spacing: 8) {
                        metric(L("今日听音","Today"), duration(Int(today?.seconds ?? 0)))
                        metric(L("近七天","Last 7 days"), duration(Int(totals.values.reduce(0) { $0 + $1.seconds })))
                        metric(L("今日平均音量","Avg. volume"), today?.percentage.map { "\($0)%" } ?? "—")
                    }
                    if totals.values.contains(where: { $0.seconds >= 60 }) {
                        week(totals, now: context.date)
                    }
                }
                note(L("按本机音频输出活动估算，静音流可能计入。音量为系统设置值，不代表入耳分贝。","Estimates use audio activity on this Mac and may include silent streams. Volume is the system setting, not sound pressure."))
            }
            if health.options.listening && health.hasRoute {
                Divider()
                toggle(L("连续听音提醒","Break reminders"), isOn: alertOption(\.breaks))
                if health.options.breaks {
                    let title = L("提醒间隔","Interval")
                    row(title) {
                        SettingsMenu(title: title, choices: [30, 45, 60, 90].map { .init($0, L("\($0) 分钟","\($0) min")) },
                                     selection: option(\.interval)).frame(width: 114)
                    }
                }
                if health.volume != nil {
                    Divider()
                    toggle(L("高音量提醒","Volume alerts"), isOn: alertOption(\.highVolume))
                    if health.options.highVolume {
                        let title = L("音量阈值","Volume threshold")
                        row(title) {
                            SettingsMenu(title: title, choices: [60, 70, 80, 90].map { .init($0, "\($0)%") },
                                         selection: option(\.threshold)).frame(width: 114)
                        }
                    }
                }
                if health.denied { note(L("请在系统设置中允许 HeyBuds 发送通知。","Allow HeyBuds notifications in System Settings.")) }
            }
        }.card()
    }
    private func week(_ totals: [Date: ListeningDay], now: Date) -> some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let maximum = max(60, totals.values.map(\.seconds).max() ?? 0)
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(-6...0, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
                let seconds = totals[date]?.seconds ?? 0
                let label = date.formatted(.dateTime.month(.abbreviated).day())
                VStack(spacing: 4) {
                    Capsule().fill(seconds > 0 ? Color.accentColor.opacity(offset == 0 ? 1 : 0.55) : .secondary.opacity(0.2))
                        .frame(width: 14, height: max(3, 38 * seconds / maximum))
                    Text(String(calendar.component(.day, from: date))).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .help(label + " · " + duration(Int(seconds)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label).accessibilityValue(duration(Int(seconds)))
            }
        }
    }
    private var posture: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggle(L("颈椎健康","Neck posture"), isOn: option(\.posture))
            note(L("实验功能。打开本页时读取耳机最近七天的姿态记录。关闭同步不改变耳机设置。","Experimental. Reads up to seven days from your earbuds when this page opens. Turning off sync leaves earbud settings unchanged."))
            if health.options.posture, let reader = health.posture, reader.active {
                Divider()
                HStack {
                    Text(reader.calibrated.map { $0 ? L("已校准","Calibrated") : L("未校准","Not calibrated") } ?? L("校准状态未知","Calibration unknown"))
                    Spacer()
                    if reader.busy { ProgressView().controlSize(.small) }
                    if reader.canCalibrate {
                        Button(L("校准…","Calibrate…")) { calibrate = true }
                            .alert(L("校准坐姿","Calibrate posture"), isPresented: $calibrate) {
                                Button(L("取消","Cancel"), role: .cancel) {}
                                Button(L("开始","Start")) { Task { await reader.calibrate() } }
                            } message: { Text(L("戴好两只耳机，坐直并目视前方，直到校准完成。","Wear both earbuds and sit upright looking straight ahead until calibration finishes.")) }
                    }
                    if reader.calibrating {
                        Button(L("停止","Stop")) { reader.stop(); health.update { $0.posture = false } }
                    } else {
                        Button { Task { await reader.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                            .disabled(reader.busy).accessibilityLabel(L("刷新姿态数据","Refresh posture data"))
                    }
                }
                if let problem = reader.problem { note(problemText(problem)) }
                if !reader.hours.isEmpty { postureSummary(reader) }
                else if !reader.busy && reader.problem == nil { note(L("近七天没有有效姿态记录。","No posture records in the past seven days.")) }
                ForEach(reader.settings, id: \.self) { id in
                    if let value = reader.switches[id] {
                        Divider()
                        toggle(settingName(id), isOn: Binding(get: { value }, set: { flag in
                            Task { await reader.set(id, enabled: flag) }
                        })).disabled(!reader.canChange(id, to: !value) || app.operationBusy)
                    }
                }
            }
        }.card()
    }
    private func postureSummary(_ reader: PostureSession) -> some View {
        let calendar = Calendar.current
        let now = Date()
        let days = (0..<7).map { calendar.date(byAdding: .day, value: -$0, to: now) ?? now }
        let totals = reader.hours.reduce(into: PostureDuration()) { total, item in
            if calendar.isDate(item.key, inSameDayAs: days[selectedDay]) { total.add(item.value) }
        }
        return VStack(alignment: .leading, spacing: 10) {
            Picker(L("日期","Day"), selection: $selectedDay) {
                ForEach(days.indices.reversed(), id: \.self) { index in
                    Text(index == 0 ? L("今天","Today") : String(calendar.component(.day, from: days[index]))).tag(index)
                }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                metric(L("有效佩戴","Wear time"), totals.worn == 0 ? "—" : duration(totals.worn))
                metric(L("低头时长","Head down"), totals.worn == 0 ? "—" : duration(totals.down))
                metric(L("低头占比","Head down %"), totals.worn == 0 ? "—" : "\(totals.down * 100 / max(1, totals.worn))%")
            }
            if totals.worn > 0 {
                ForEach([0,1,2], id: \.self) { index in
                    let seconds = [totals.upright, totals.mild, totals.deep][index]
                    HStack {
                        Text([L("正常","Upright"), L("轻度低头","Mild"), L("重度低头","Deep")][index])
                            .frame(width: 62, alignment: .leading)
                        ProgressView(value: Double(seconds), total: Double(totals.worn))
                            .tint([Color.green, .orange, .red][index])
                        Text(duration(seconds)).monospacedDigit()
                    }.font(.caption)
                }
            }
        }
    }
    private func settingName(_ id: UInt8) -> String {
        switch id {
        case PostureCodec.monitor: L("姿态监测","Posture tracking")
        case PostureCodec.fatigue: L("疲劳提醒","Fatigue reminders")
        case PostureCodec.exercise: L("活动提醒","Movement reminders")
        default: L("提示音","Reminder sound")
        }
    }
    private func problemText(_ problem: PostureSession.Problem) -> String {
        switch problem {
        case .unavailable: L("未能确认耳机设置，请刷新。","Could not confirm earbud settings. Refresh to retry.")
        case .wearBoth: L("请先佩戴两只耳机。","Wear both earbuds first.")
        case .calibration: L("未能确认校准结果，请坐直后刷新重试。","Calibration not confirmed. Sit upright and retry.")
        case .history: L("未能读取姿态记录，请刷新。","Could not read posture records. Refresh to retry.")
        case .unconfirmed: L("未能确认设置，刷新后再试。","Setting not confirmed. Refresh to retry.")
        }
    }
}
