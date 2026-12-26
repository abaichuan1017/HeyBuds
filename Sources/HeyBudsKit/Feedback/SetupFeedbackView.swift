// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct SetupFeedbackView: View {
    private let report: SetupFeedback?
    private let onDone: () -> Void
    @AppStorage("HeySound.privateFeedback.v1.optIn") private var automatic = false
    @ViewState private var remember = false
    @ViewState private var saved: URL?
    @ViewState private var attemptedSave = false
    @ViewState private var sending = false
    @ViewState private var delivered = false
    @ViewState private var status = ""
    @ViewState private var askPublic = false
    @ViewState private var pending = false

    public init(product: String, version: String?, model: String, firmware: String? = nil,
                results: [String:String], onDone: @escaping () -> Void) {
        report = SetupFeedback(product: product, version: version, model: model, firmware: firmware, results: results)
        self.onDone = onDone
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text(L("适配结果", "Setup results")).font(.title.bold())
                if let report {
                    if let saved {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([saved]) } label: {
                            Label(L("已保存在本机，在访达中查看", "Saved locally · Show in Finder"), systemImage: "folder")
                        }.buttonStyle(.link)
                    } else if attemptedSave {
                        Label(L("无法保存到本机，请检查可用空间。反馈尚未发送。",
                                "Couldn’t save the report. Check available storage. Nothing was sent."), systemImage: "exclamationmark.triangle")
                        Button(L("重试保存", "Retry saving")) { save(report) }
                    }
                    preview(report)
                    Text(L("私下反馈会通过 Cloudflare 发送给维护者，保存在 GitHub 私有仓库。只发送上面的型号、版本和验证结果。不会附带设备地址、昵称、序列号、原始日志或健康数据。",
                           "Private feedback goes through Cloudflare to the maintainer’s private GitHub repository. Only the model, versions and results shown above are sent. Device addresses, nicknames, serial numbers, raw logs and health data are excluded."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if FeedbackService.endpoint == nil {
                        Text(L("私下反馈暂未开放。你可以保留本机报告、导出或选择其他反馈方式。",
                               "Private submission isn’t available yet. Keep the local report, export it or choose another method."))
                            .foregroundStyle(.secondary)
                    } else if !delivered {
                        if automatic {
                            Toggle(L("自动私下发送，以后也适用", "Send private reports automatically"), isOn: $automatic)
                                .disabled(sending)
                        } else {
                            Toggle(L("我同意以后自动私下发送这类报告，可在首页关闭",
                                     "I agree to send future reports privately and automatically. I can turn this off on the home screen."), isOn: $remember)
                                .disabled(sending || saved == nil)
                        }
                        HStack {
                            Button(L("私下发送", "Send privately")) {
                                pending = false
                                Task { await submit(report, optIn: remember) }
                            }.buttonStyle(.borderedProminent).disabled(sending || saved == nil || pending)
                            if sending { ProgressView().controlSize(.small) }
                        }
                    }
                    if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
                    Divider()
                    HStack {
                        Button(L("公开 Issue…", "Public issue…")) { askPublic = true }
                        Button(L("邮件草稿…", "Email draft…")) { draft(report, publicIssue: false) }
                        Button(L("导出…", "Export…")) { export(report) }
                    }.disabled(sending || pending || saved == nil)
                    .alert(L("要将预览内容带到 GitHub 吗？", "Open this report on GitHub?"), isPresented: $askPublic) {
                        Button(L("取消", "Cancel"), role: .cancel) {}
                        Button(L("打开公开草稿", "Open public draft")) { draft(report, publicIssue: true) }
                    } message: {
                        Text(L("打开时会将预览内容传给 GitHub。你提交 Issue 后，所有人都能看到。",
                               "Opening the draft sends the preview to GitHub. Anyone can read it if you submit the issue."))
                    }
                } else {
                    Text(L("无法生成安全的反馈预览。已通过的本机适配仍保留，没有发送任何内容。",
                           "A safe preview couldn’t be created. Local setup is preserved. Nothing was sent."))
                }
                HStack {
                    Spacer()
                    Button(delivered || saved == nil ? L("完成", "Done") : L("仅保存在本机", "Keep locally")) {
                        pending = false
                        onDone()
                    }.disabled(sending)
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if pending {
                // Keep the cancellation controls visible even when the report needs scrolling.
                HStack {
                    Label(L("即将私下发送", "Sending privately soon"), systemImage: "clock")
                    Spacer()
                    Button(L("这次不发送", "Skip this report")) { pending = false }
                    Button(L("关闭自动发送", "Turn off automatic sending")) {
                        pending = false
                        automatic = false
                    }
                }.padding().background(.regularMaterial)
            }
        }
        .task {
            guard let report, !attemptedSave else { return }
            save(report)
            guard saved != nil, FeedbackService.endpoint != nil, automatic else { return }
            pending = true
            do { try await Task.sleep(for: .seconds(4)) } catch { pending = false; return }
            let proceed = pending && automatic && !Task.isCancelled
            pending = false
            if proceed { await submit(report, optIn: false) }
        }
        .onChange(of: automatic) { _, enabled in if !enabled { pending = false; remember = false } }
    }

    private func preview(_ report: SetupFeedback) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("反馈预览", "Report preview")).font(.headline)
            Text(report.model).textSelection(.enabled)
            Text((report.product == "heybuds" ? "HeyBuds " : "HeySpeaker ") + report.version + "  ·  HeySound Helper " + report.helper)
                .foregroundStyle(.secondary)
            if let fw = report.firmware { Text(L("固件 ", "Firmware ") + fw) }
            ForEach(SetupFeedback.fields, id: \.self) { key in
                if let result = report.results[key] {
                    LabeledContent(fieldName(key)) { Text(statusName(result)).fontWeight(.medium) }
                }
            }
        }.card()
    }

    private func fieldName(_ key: String) -> String {
        switch key {
        case "connection": L("连接", "Connection")
        case "battery": L("电量", "Battery")
        case "anc": L("降噪", "Noise cancellation")
        case "transparency": L("通透", "Transparency")
        case "off": L("关闭听音模式", "Noise control off")
        case "multipoint": L("双设备连接", "Multipoint")
        case "eq": L("均衡器", "Equalizer")
        case "game": L("游戏模式", "Game mode")
        case "spatial": L("空间音频", "Spatial audio")
        case "volume": L("音量", "Volume")
        case "lighting": L("灯光", "Lighting")
        case "input": L("输入源", "Input")
        default: key
        }
    }

    private func statusName(_ key: String) -> String {
        switch key {
        case "passed": L("已验证", "Verified")
        case "failed": L("未通过", "Failed")
        case "skipped": L("已跳过", "Skipped")
        case "restoreFailed": L("未能确认恢复", "Restore unconfirmed")
        default: L("已停止", "Stopped")
        }
    }

    private func save(_ report: SetupFeedback) {
        attemptedSave = true
        saved = try? report.save()
    }

    private func submit(_ report: SetupFeedback, optIn: Bool) async {
        guard !sending, !delivered, saved != nil else { return }
        sending = true
        defer { sending = false }
        do {
            let result = try await FeedbackService.send(report)
            if optIn { automatic = true }
            delivered = true
            status = result == .sent ? L("已私下提交，谢谢。", "Sent privately. Thank you.")
                : L("已收到相同报告，没有重复提交。", "The same report was already received.")
        } catch FeedbackService.Problem.throttled {
            status = L("发送次数过多，请稍后重试。报告已留在本机。", "Too many attempts. Try again later. Your report is saved locally.")
        } catch {
            status = L("无法确认送达。报告已留在本机，不会自动改用公开渠道。",
                       "Delivery couldn’t be confirmed. Your report stays on this Mac. It will never be posted publicly as a fallback.")
        }
    }

    private func draft(_ report: SetupFeedback, publicIssue: Bool) {
        guard let url = try? report.draft(publicIssue: publicIssue), NSWorkspace.shared.open(url) else {
            status = L("无法打开草稿，请改用导出。", "Couldn’t open the draft. Try exporting instead.")
            return
        }
        if !publicIssue { status = L("请在邮件草稿中填写收件人并确认内容。", "Add the recipient and review your draft in Mail.") }
    }

    private func export(_ report: SetupFeedback) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "HeySound-Feedback.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try report.encoded().write(to: url, options: .atomic); status = L("已导出。", "Exported.") }
        catch { status = L("导出失败，请检查保存位置。", "Couldn’t export. Check the destination.") }
    }
}
