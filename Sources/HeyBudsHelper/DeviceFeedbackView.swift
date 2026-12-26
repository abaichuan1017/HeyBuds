// SPDX-License-Identifier: GPL-3.0-or-later
import HeyBudsKit
import AppKit
import SwiftUI
import HeyBudsProtocol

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
