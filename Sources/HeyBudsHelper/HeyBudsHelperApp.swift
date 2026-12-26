// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import HeyBudsKit
import HeyBudsBluetooth
import HeyBudsProtocol

@main struct HeyBudsHelperApp: App {
    @NSApplicationDelegateAdaptor(HelperDelegate.self) private var delegate
    var body: some Scene {
        Window("HeyBuds Helper", id: "setup") {
            HelperRoot()
                .frame(minWidth: 480, idealWidth: 510, minHeight: 518, idealHeight: 560)
        }
        .defaultSize(width: 510, height: 560)
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

@MainActor final class HelperDelegate: NSObject, NSApplicationDelegate {
    private var applicationLease: SessionLease?
    func applicationWillFinishLaunching(_ notification: Notification) {
        applicationLease = SessionLease(.helper)
        guard applicationLease == nil, case .held(let pid) = SessionLease.status(.helper) else { return }
        if let pid, let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == AppIdentity.helperID {
            app.activate(options: [])
        }
        NSApp.terminate(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct HelperRoot: View {
    @ViewState private var flow: SetupFlow?
    @ViewState private var failed = false

    var body: some View {
        Group {
            if let flow {
                HelperView(flow: flow)
                    .preferredColorScheme(flow.app.appearance == "dark" ? .dark : flow.app.appearance == "light" ? .light : nil)
                    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                        flow.stop()
                        flow.app.willSleep()
                    }
                    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                        flow.app.wake()
                    }
                    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { event in
                        guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                              app.bundleIdentifier == AppIdentity.legacyBundleID || app.bundleIdentifier == AppIdentity.bundleID
                        else { return }
                        flow.recheckController()
                    }
                    .onDisappear { flow.stop(); flow.app.stop() }
            } else if failed {
                ContentUnavailableView(L("无法加载设备目录","Unable to load the device catalog"), systemImage: "exclamationmark.triangle")
            } else { ProgressView().controlSize(.small) }
        }
        .task {
            guard flow == nil else { return }
            let shared = UserDefaults(suiteName: AppIdentity.bundleID)
            UserDefaults.standard.register(defaults: [
                "language": shared?.string(forKey: "language") ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh" : "en"),
                "appearance": shared?.string(forKey: "appearance") ?? "system"
            ])
            do {
                let catalog = try await Task.detached(priority: .userInitiated) { try ModelCatalog() }.value
                guard !Task.isCancelled else { return }
                let app = AppModel(catalog: catalog, role: .helper, sharedDirectory: SessionLease.directory,
                                   profileDefaults: shared)
                app.interactive = true
                flow = SetupFlow(app: app)
                app.start()
            } catch { failed = true }
        }
    }
}

struct HelperView: View {
    let flow: SetupFlow
    private var app: AppModel { flow.app }
    @ViewState private var showingCheck = false
    @ViewState private var refreshing = false
    @ViewState private var sharing: LocalReport?

    private func refreshDevices() {
        refreshing = true
        Task { await app.rescan(); refreshing = false }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let battery = flow.battery {
                BatterySetupView(app: app, wizard: battery, close: flow.stop)
            } else if let device = flow.device {
                if showingCheck {
                    NoiseCheckView(app: app, device: device) { showingCheck = false; flow.stop() }
                } else {
                    LocalSetupView(flow: flow, device: device, checkNoise: { showingCheck = true })
                }
            } else { introduction }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: flow.device?.id)
        .onChange(of: flow.device?.id) { _, _ in showingCheck = false }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: EarbudIcon.pair).font(.system(size: 25)).frame(width: 36)
                    .accessibilityHidden(true)
                DeviceMenu(title: app.candidate?.name ?? L("选择耳机", "Select headphones")) {
                    ForEach(app.candidates) { item in
                        Button { app.select(item.id) } label: {
                            let label = item.name + (item.audioConnected ? "" : L(" · 未连接", " · Offline"))
                            if app.selectedID == item.id { Label(label, systemImage: "checkmark") }
                            else { Text(label) }
                        }
                    }
                    Divider()
                    Button(L("蓝牙设置…", "Bluetooth Settings…"), action: app.bluetoothSettings)
                }
                .accessibilityLabel(L("选择耳机", "Select headphones"))
                .accessibilityValue(app.candidate?.name ?? L("未选择", "None selected"))
                Spacer()
                Button(action: refreshDevices) {
                    Image(systemName: "arrow.clockwise").symbolEffect(.rotate, isActive: refreshing && !reduceMotion)
                }.disabled(refreshing).buttonStyle(.plain).help(L("刷新设备", "Refresh devices"))
                BluetoothStatusButton(connected: app.bluetoothConnected, actionLabel: L("打开蓝牙设置", "Open Bluetooth Settings"),
                                      state: app.status, action: app.bluetoothSettings)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("为我的设备适配", "Set up my device")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(L("每项通过后自动保存到这台 Mac。可以跳过不支持的功能，或随时停止。",
                               "Each verified feature is saved on this Mac. Skip unsupported features or stop at any time."))
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        step("antenna.radiowaves.left.and.right", L("测试连接", "Test connection"),
                             L("读取耳机状态，不修改设置。", "Read headphone status without changing settings."))
                        Divider()
                        step("waveform", L("降噪、通透与关闭", "ANC, transparency and off"),
                             L("切换模式，核对读数，再恢复原状态。", "Switch modes, verify the readings and restore the original setting."))
                        Divider()
                        step("laptopcomputer.and.iphone", L("双设备连接", "Dual connection"),
                             L("耳机提供可验证的开关时可选。", "Optional when the headset reports a verifiable switch."))
                    }.card(verticalPadding: 16)
                    if !app.pendingRestorations.isEmpty {
                        Label(L("上次测试未确认恢复。请检查耳机设置，点“测试连接”后确认。","Restoration was not confirmed. Check your headphones, then select Test connection to confirm.") + " " +
                              app.pendingRestorations.map(\.title).joined(separator:" · "), systemImage:"exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    if let device = app.candidate, !app.unlisted(device) {
                        Label(L("型号已收录，测试不会覆盖内置适配。","This model has built-in support. Tests won’t replace it."), systemImage: "checkmark.seal")
                    } else if let saved = flow.saved {
                        SavedControls(profile: saved)
                    }
                    if app.helperSelectionMissing {
                        Text(L("所选耳机暂未显示。请重新连接，或选择其他耳机。", "Your selection is unavailable. Reconnect it or choose other headphones."))
                    } else if let message = flow.identityWarning {
                        Text(message).foregroundStyle(.orange)
                    } else if !app.bluetoothConnected {
                        Label(L("请先在蓝牙设置中连接耳机。","Connect your headphones in Bluetooth Settings."), systemImage: "headphones").foregroundStyle(.secondary)
                    }
                    if let message = app.error ?? flow.warning {
                        Text(message).foregroundStyle(app.error == nil ? Color.secondary : .orange)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button(L("蓝牙设置…", "Bluetooth Settings…"), action: app.bluetoothSettings)
                if let device = app.candidate, device.systemAudioOnly, device.adaptationAddress != nil,
                   app.catalog.systemBatteryProfile(named: device.name) == nil {
                    Button(L("系统电量", "System battery")) { flow.start(batteryOnly: true) }.disabled(!device.audioConnected)
                }
                Spacer()
                if let device = app.candidate, flow.identityWarning != nil {
                    Button(L("反馈…", "Feedback…")) {
                        sharing = LocalReport(device: device, session: nil, scanned: false)
                    }
                    Button(L("刷新设备", "Refresh devices"), action: refreshDevices)
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(refreshing)
                } else {
                    Button(L("测试连接", "Test connection")) { flow.start() }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                        .disabled(refreshing || !app.bluetoothConnected || app.candidate?.automaticallyVisible != true)
                }
            }.controlSize(.large)
        }.padding(22)
        .sheet(item: $sharing) { report in
            DeviceFeedbackView(outcome: .controls(report), back: { sharing = nil }).frame(width: 470, height: 450)
        }
    }

    private func step(_ icon: String, _ title: String, _ description: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .frame(width: 38, height: 38).foregroundStyle(.tint).background(.tint.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(description).foregroundStyle(.secondary).font(.callout)
            }
        }.accessibilityElement(children: .combine)
    }
}
