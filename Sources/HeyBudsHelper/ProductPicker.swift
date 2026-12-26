// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsKit

struct ProductPicker: View {
    let select: (SetupProduct) -> Void
    @AppStorage("HeySound.privateFeedback.v1.optIn") private var autoFeedback = false
    @ViewState private var hovered: SetupProduct?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("要适配哪种设备？", "What would you like to set up?"))
                    .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(L("选择后，助手会在 GitHub 核对对应产品的最新正式版和适配配置。检查版本时不会上传设备信息。",
                       "Helper checks GitHub for the latest stable release and a matching setup profile. This check sends no device information."))
                    .foregroundStyle(.secondary)
                ForEach(SetupProduct.allCases) { product in
                    let buds = product == .heybuds
                    Button { select(product) } label: {
                        HStack(spacing: 16) {
                            let color = buds ? Color.blue : .indigo
                            Image(systemName: buds ? "headphones" : "hifispeaker.fill")
                                .font(.system(size: 27, weight: .medium))
                                .foregroundStyle(color).frame(width: 58, height: 58)
                                .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 15))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(product.title).font(.caption.bold()).foregroundStyle(color)
                                Text(buds ? L("蓝牙耳机", "Bluetooth headphones") : L("蓝牙音箱", "Bluetooth speakers"))
                                    .font(.title3.bold())
                                Text(buds ? L("听音模式、双设备连接", "Listening modes and dual connection") :
                                        L("音量、灯光、输入源", "Volume, lighting and input source"))
                                    .foregroundStyle(.secondary).font(.callout)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .padding(6).card(verticalPadding: 15)
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint.opacity(hovered == product ? 0.6 : 0)) }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { hovered = $0 ? product : nil }
                }
                Divider()
                if autoFeedback {
                    Toggle(L("自动发送私下反馈", "Automatically send private feedback"), isOn: $autoFeedback)
                        .toggleStyle(.switch)
                } else {
                    Label(L("先保存在这台 Mac 上。结束后可预览结果，再决定是否反馈。",
                            "Results are saved on this Mac first. Preview them before deciding whether to share."),
                          systemImage: "lock").foregroundStyle(.secondary)
                }
            }.padding(30)
        }.scrollBounceBehavior(.basedOnSize)
    }
}
