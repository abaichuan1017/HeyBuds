// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsProtocol
import HeyBudsBluetooth

package typealias ViewState<Value> = SwiftUI.State<Value>

private struct Card: ViewModifier {
    var verticalPadding:CGFloat=12
    func body(content:Content) -> some View {
        content.padding(.horizontal,12).padding(.vertical,verticalPadding).frame(maxWidth:.infinity,alignment:.leading)
            .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:16))
    }
}
extension View { package func card(verticalPadding:CGFloat=12) -> some View { modifier(Card(verticalPadding:verticalPadding)) } }

// The same SF Symbols used by the MIT-licensed Realme menu bar controller.
package enum EarbudIcon {
    package static let pair="airpods.pro"
    package static let enclosure="airpods.pro.chargingcase.wireless.fill"
}

package func noiseLabel(_ mode:NoiseMode) -> String {
    switch mode {
    case .off:return L("关闭","Off"); case .transparency:return L("通透","Transparency"); case .anc:return L("降噪","ANC")
    case .talkThru: return L("对话","TalkThru")
    case .wind: return L("抗风噪","Wind reduction")
    case .smart:return L("智能","Smart"); case .deep:return L("深度","High"); case .medium:return L("中度","Medium")
    case .light:return L("轻度","Low"); case .adaptive:return L("自适应","Adaptive")
    }
}
package func noiseSymbol(_ mode:NoiseMode) -> String { [.off:"circle.dashed",.anc:"waveform",.transparency:"ear",.adaptive:"sparkles",.talkThru:"bubble.left.and.bubble.right"][mode] ?? "waveform" }
package func spatialLabel(_ mode:UInt8) -> String { mode == 0 ? L("关闭","Off") : mode == 1 ? L("固定空间音频","Fixed spatial audio") : L("头部追踪","Head tracking") }
package func featureLabel(_ key:String) -> String {
    switch key {
    case "outputMute":return L("输出静音","Mute output")
    case "wear":return L("佩戴检测","In-ear detection")
    case "game":return L("游戏模式","Game mode")
    case "dual":return L("双设备连接","Dual connection")
    case "wind":return L("抗风噪","Wind noise reduction")
    case "voice":return L("人声增强","Voice enhancement")
    case "hearingProtection":return L("听力保护","Hearing protection")
    case "hearing":return L("听力增强","Hearing enhancement")
    case "longBattery":return L("长续航模式","Long battery mode")
    case "posture":return L("颈椎健康提醒","Posture reminders")
    case "autoAnswer":return L("自动接听","Auto answer")
    case "spatialSound":return L("空间音效","Spatial sound")
    default:return key
    }
}
package extension LocalControl {
    var title: String {
        switch self {
        case .listening: L("降噪与通透", "Noise control")
        case .equalizer: L("均衡器", "Equalizer")
        case .spatial: L("空间音频", "Spatial audio")
        default: featureLabel(feature?.key ?? rawValue)
        }
    }
}

package extension LocalValue {
    var title: String {
        switch self {
        case .mode(let mode): mode.group == .anc && mode != .anc ? noiseLabel(mode) + L("降噪", " ANC") : noiseLabel(mode)
        case .flag(let on): on ? L("开启", "On") : L("关闭", "Off")
        case .preset(let id): L("预设 ", "Preset ") + String(id)
        case .scene(let id): spatialLabel(id)
        }
    }
}
