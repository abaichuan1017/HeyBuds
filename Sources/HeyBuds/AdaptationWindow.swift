// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

/// A sheet attached to the menu popover would disappear on the first visit to Settings.
@MainActor final class AdaptationWindow: NSObject, NSWindowDelegate {
    private static var active: [String: AdaptationWindow] = [:]
    private let window = NSWindow(contentRect: NSRect(origin: .zero, size: AdaptationView.size),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)

    static func show(device: DeviceCandidate, app: AppModel) {
        if active[device.id] == nil {
            let owner = AdaptationWindow()
            active[device.id] = owner
            let window = owner.window
            window.isReleasedWhenClosed = false
            window.delegate = owner
            window.title = L("HeyBuds · 设备适配", "HeyBuds · Device support")
            window.contentViewController = NSHostingController(rootView: AdaptationView(
                app: app, wizard: DeviceAdaptation(device: device, app: app),
                close: { [weak window] in window?.close() }))
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        active[device.id]?.window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window.contentViewController = nil
        Self.active = Self.active.filter { $0.value !== self }
    }
}

struct AdaptationView: View {
    static let size = NSSize(width: 454, height: 500)
    let app: AppModel
    let wizard: DeviceAdaptation
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var sharing = false
    @ViewState private var confirmRemoval = false
    @ViewState private var batteryTab = false

    private var local: Bool { app.unlisted(wizard.device) || app.localProfiles.saved(for: wizard.device) != nil }

    private var hasBatteryTab: Bool {
        wizard.device.systemAudioOnly && app.catalog.systemBatteryProfile(named: wizard.device.name) == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if hasBatteryTab {
                Picker(L("适配项目", "Check"), selection: $batteryTab) {
                    Text(L("蓝牙状态与功能", "Status & controls")).tag(false)
                    Text(L("系统电量", "System battery")).tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 22).padding(.top, 16)
                .disabled(app.operationBusy || app.localSession?.awaitingRestore == true || app.learningID == wizard.device.id && app.connecting)
            }
            if !batteryTab && local {
                LocalSetupView(app: app, device: wizard.device, close: close)
            } else if !batteryTab {
                NoiseCheckView(app: app, device: wizard.device, close: close)
            } else if sharing {
                DeviceFeedbackView(outcome: wizard.feedback, back: { sharing = false })
            } else {
                setup
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .preferredColorScheme(app.appearance == "dark" ? .dark : app.appearance == "light" ? .light : nil)
        .onChange(of: app.candidates) { _, _ in
            if batteryTab { wizard.connectionChanged() }
        }
        .onChange(of: batteryTab) { _, enabled in
            if !enabled { sharing = false; wizard.restart() }
        }
        .task(id: batteryTab ? wizard.step : nil) {
            guard batteryTab else { return }
            if wizard.step == .secondRead {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
            await wizard.measure()
        }
        .alert(L("移除此设备的本机电量适配？", "Remove local battery support?"), isPresented: $confirmRemoval) {
            Button(L("移除", "Remove"), role: .destructive) { wizard.remove(); close() }
            Button(L("取消", "Cancel"), role: .cancel) { }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: wizard.step == .saved ? "checkmark" : "headphones").font(.title2.weight(.medium))
                    .frame(width: 42, height: 42).background(.tint.opacity(0.12), in: Circle()).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(wizard.device.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(L("系统电量", "System battery levels")).foregroundStyle(.secondary)
                }
                Spacer()
                if wizard.step == .saved {
                    Button(L("移除适配…", "Remove…")) { confirmRemoval = true }.controlSize(.small)
                }
            }
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i < progress ? Color.accentColor : Color.secondary.opacity(0.18)).frame(height: 4)
                }
            }.accessibilityHidden(true)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: progress)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: wizard.step)
            Divider()
            HStack {
                Button(wizard.step == .saved ? L("完成", "Done") : L("取消", "Cancel"), action: close)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                actions
            }.controlSize(.large)
        }.padding(22)
    }

    private var progress: Int {
        switch wizard.step {
        case .firstRead, .failed, .unavailable: return 1
        case .disconnect, .reconnect, .secondRead: return 2
        case .review, .saved: return 3
        }
    }

    private func heading(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func readings(_ title: String, _ display: BatteryDisplay) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(display.accessibilityValue).font(.body.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var details: some View {
        switch wizard.step {
        case .firstRead, .secondRead:
            heading(wizard.step == .firstRead ? L("正在读取电量", "Reading battery levels") : L("正在复查电量", "Checking again"),
                    L("仅在本机读取 macOS 提供的电量，不向耳机发送控制指令。", "HeyBuds reads the levels macOS reports locally. No control commands are sent."))
            ProgressView().controlSize(.small)
        case .disconnect, .reconnect:
            if wizard.step == .disconnect {
                heading(L("请先断开设备", "Disconnect your device"),
                        L("核对下方电量后，在蓝牙设置中断开这台设备。不要取消配对。", "Check these levels, then disconnect this device in Bluetooth Settings. Keep it paired."))
            } else {
                heading(L("请重新连接同一设备", "Reconnect the same device"),
                        L("已检测到断开。重新连接后，HeyBuds 会自动复查电量。", "Disconnect detected. HeyBuds will check the levels again when you reconnect."))
            }
            if let first = wizard.first { readings(L("首次读取", "First reading"), first) }
            Text(L("若状态没有更新，请点击「刷新」。", "If the status hasn’t changed, click Refresh.")).foregroundStyle(.secondary)
        case .review:
            heading(L("确认电量读数", "Check both readings"),
                    L("请对照 macOS 核对两次读数，仅启用两次都能读取的电量项。", "Check both readings against macOS. Only fields reported twice will be enabled."))
            if let first = wizard.first { readings(L("首次读取", "First reading"), first) }
            if let second = wizard.second { readings(L("重连后 · 将启用", "After reconnecting · To enable"), second) }
        case .saved:
            heading(L("已在本机启用", "Enabled on this Mac"),
                    L("打开菜单栏即可查看电量。欢迎反馈结果，帮助更多人适配同款设备。", "Open the menu bar panel to see your battery levels. Your feedback can help others with the same model."))
            if let profile = wizard.profile {
                Label(profile.partLabels, systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(.green)
            }
            Text(L("稍后可在设备菜单中选择「设备适配」→「电量」。", "Return here from Device support → Battery in the device menu."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .unavailable:
            if wizard.device.adaptationAddress == nil {
                heading(L("未找到配对记录", "Pairing record missing"),
                        L("请在蓝牙设置中确认配对，再从设备菜单重新打开适配。", "Check the pairing in Bluetooth Settings, then reopen setup from the device menu."))
            } else {
                heading(L("暂时无法适配", "Battery levels unavailable"),
                        L("macOS 未提供可确认的耳机电量。仍可使用连接提醒和音量调节。", "macOS didn’t report usable headphone battery levels. Connection alerts and volume remain available."))
            }
            Label(L("可以反馈型号，帮助我们了解哪些设备仍需支持。", "Share your model to help us identify devices that need support."),
                  systemImage: "bubble.left").foregroundStyle(.secondary)
        case .failed:
            heading(L("请重新检查连接", "Check the connection"),
                    L("请确认原设备已连接，蓝牙访问已允许，然后重新读取电量。", "Reconnect the original device, check Bluetooth access, then try again."))
        }
    }

    @ViewBuilder private var actions: some View {
        switch wizard.step {
        case .disconnect, .reconnect:
            Button(L("刷新", "Refresh")) { Task { await app.rescan(); wizard.connectionChanged() } }
            Button(L("打开蓝牙设置", "Bluetooth Settings"), action: app.bluetoothSettings).buttonStyle(.glassProminent)
        case .review:
            Button(L("重新检测", "Retry")) { wizard.restart() }
            Button(L("确认并在本机使用", "Confirm and enable")) { wizard.save() }.buttonStyle(.glassProminent)
        case .saved:
            Button(L("反馈适配结果…", "Share feedback…")) { sharing = true }.buttonStyle(.glassProminent)
        case .unavailable, .failed:
            Button(L("反馈型号…", "Send feedback…")) { sharing = true }
            if wizard.device.adaptationAddress == nil {
                Button(L("蓝牙设置", "Bluetooth Settings"), action: app.bluetoothSettings).buttonStyle(.glassProminent)
            } else {
                Button(L("重新检测", "Retry")) { Task { await app.rescan(); wizard.restart() } }.buttonStyle(.glassProminent)
            }
        default: EmptyView()
        }
    }
}

extension SystemBatteryProfile {
    var partLabels: String {
        Part.allCases.filter(battery.contains).map { part -> String in
            switch part {
            case .main: return BatteryDisplay.Part.headphones.name
            case .left: return BatteryDisplay.Part.left.name
            case .right: return BatteryDisplay.Part.right.name
            case .enclosure: return BatteryDisplay.Part.enclosure.name
            }
        }.joined(separator: " · ")
    }
}
