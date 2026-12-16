// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import HeyBudsProtocol

/// The share boundary deliberately cannot receive a Bluetooth record, nickname or numeric reading.
struct DeviceFeedback {
    typealias Parts = Set<SystemBatteryProfile.Part>
    enum Outcome: Equatable {
        case noise(NoiseReport)
        case controls(LocalReport)
        case enabled(Parts)
        case unavailable(Parts, Parts?)
        case missingIdentity
        case incomplete
    }

    let title: String
    let body: String
    let url: URL
    var text: String { title + "\n\n" + body }

    init?(model: String, outcome: Outcome) {
        let name = model.trimmingCharacters(in: .whitespaces)
        guard SystemBatteryProfile.isPublicModel(name),
              name.range(of: #"(?i)^(headphones?|earbuds?|speaker|bluetooth audio|耳机|音箱)$"#,
                         options: .regularExpression) == nil else { return nil }
        func fields(_ parts: Parts) -> String {
            let keys = SystemBatteryProfile.Part.allCases.filter(parts.contains).map(\.rawValue)
            return keys.isEmpty ? L("无", "None") : keys.joined(separator: ", ")
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let title: String
        switch outcome {
        case .noise: title = "[ANC] " + name
        case .controls: title = "[Controls] " + name
        default: title = "[Device] " + name
        }
        var lines = ["HeyBuds \(AppIdentity.version) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"]
        switch outcome {
        case .noise(let report):
            lines += report.lines
        case .controls(let report):
            lines += report.lines
        case .enabled(let parts):
            lines.append(L("断开重连后已核对，并在本机启用电量显示。", "Checked after reconnecting and enabled locally."))
            lines.append(L("两次均读到的电量项", "Battery fields seen twice") + " · " + fields(parts))
        case .unavailable(let first, let second):
            lines.append(L("未能启用电量显示。", "Battery support could not be enabled."))
            lines.append(L("首次读取", "First reading") + " · " + fields(first))
            if let second { lines.append(L("重连后", "After reconnecting") + " · " + fields(second)) }
        case .missingIdentity:
            lines.append(L("已连接音频输出，无法匹配蓝牙配对记录。", "Connected audio output without a matching Bluetooth pairing record."))
        case .incomplete:
            lines.append(L("未完成电量验证，请协助检查。", "The battery check could not be completed. Please investigate."))
        }
        let body = lines.map { "- " + $0 }.joined(separator: "\n")
        var link = URLComponents(url: AppIdentity.projectURL.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)
        link?.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body)]
        // Preserve the '+' in product names when GitHub decodes form-style query values.
        let query = link?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        link?.percentEncodedQuery = query
        guard let url = link?.url else { return nil }
        self.title = title
        self.body = body
        self.url = url
    }
}

extension DeviceAdaptation {
    var feedback: DeviceFeedback.Outcome {
        if step == .saved, let profile { return .enabled(profile.battery) }
        if device.adaptationAddress == nil { return .missingIdentity }
        if step == .unavailable { return .unavailable(initialParts, recheckedParts) }
        return .incomplete
    }
}

struct DeviceFeedbackView: View {
    let outcome: DeviceFeedback.Outcome
    let back: () -> Void
    @ViewState private var model = ""
    @ViewState private var copied = false
    @ViewState private var openFailed = false
    @FocusState private var focused: Bool

    var body: some View {
        let draft = DeviceFeedback(model: model, outcome: outcome)
        VStack(alignment: .leading, spacing: 14) {
            Text(L("反馈设备适配", "Share device feedback")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(L("请手动填写公开型号，勿填蓝牙昵称、地址或序列号。", "Enter the public model name, without nicknames, addresses or serial numbers."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField(L("品牌和型号", "Brand and model"), text: $model)
                .focused($focused).textFieldStyle(.roundedBorder).controlSize(.large)
                .onChange(of: model) { _, _ in copied = false; openFailed = false }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("分享预览", "Preview")).font(.caption).foregroundStyle(.secondary)
                    if let draft {
                        Text(verbatim: draft.title).font(.headline)
                        Text(verbatim: draft.body).lineSpacing(3)
                    } else {
                        Text(model.isEmpty ? L("填写型号后，在这里核对将要分享的内容。", "Enter a model to preview what you’ll share.")
                             : L("请检查型号，移除特殊符号和可能的个人信息。", "Check the model and remove special characters or personal information."))
                            .foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            Text(openFailed ? L("无法打开浏览器。可以复制以上内容。", "The browser couldn’t open. Copy the text instead.")
                 : L("打开时会把以上内容传给 GitHub。登录并确认创建 Issue 后才会公开，也可只复制到本机。",
                     "Opening GitHub sends this draft to GitHub. Sign in and create the issue to publish it, or just copy it locally."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button(L("返回", "Back"), action: back).keyboardShortcut(.cancelAction)
                Spacer()
                Button(copied ? L("已复制", "Copied") : L("复制", "Copy")) {
                    guard let draft else { return }
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(draft.text, forType: .string)
                }.disabled(draft == nil)
                Button(L("在 GitHub 打开", "Open in GitHub")) {
                    guard let draft else { return }
                    openFailed = !NSWorkspace.shared.open(draft.url)
                }.disabled(draft == nil).buttonStyle(.glassProminent)
            }.controlSize(.large)
        }
        .padding(22)
        .onAppear { focused = true }
    }
}
