import SwiftUI

private extension LuminaInput {
    var title: String {
        switch self {
        case .bluetooth: tr("蓝牙", "Bluetooth")
        case .analog: tr("模拟 (3.5 mm)", "Analog (3.5 mm)")
        case .pc: "PC (USB-C)"
        case .usb: "USB"
        }
    }
}

private extension LuminaMode {
    var title: String {
        switch self {
        case .off: tr("关闭", "Off")
        case .solid: tr("常亮", "Static")
        case .breathe: tr("呼吸", "Breathe")
        case .rainbow: tr("彩虹", "Rainbow")
        case .music: tr("音乐律动", "Music")
        case .aurora: tr("极光", "Aurora")
        }
    }
}

private extension LuminaTint {
    var title: String {
        switch self {
        case .ice: tr("冰蓝", "Ice")
        case .lilac: tr("浅紫", "Lilac")
        case .pink: tr("粉红", "Pink")
        case .flame: tr("橙色", "Orange")
        case .mint: tr("薄荷绿", "Mint")
        case .white: tr("白色", "White")
        }
    }

    var color: Color {
        Color(red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
    }
}

struct LuminaView: View {
    @ObservedObject var model: LuminaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.phase {
            case .idle:
                HStack {
                    Text(tr("音箱输入与灯效", "Input & lighting"))
                    Spacer()
                    Button(tr("查找音箱", "Find speaker")) { model.scan() }
                }
                if model.message.isEmpty {
                    Text(tr("仅限固件 1.0.1。请先退出手机上的音箱控制应用。",
                            "Firmware 1.0.1 only. Quit the phone controller first."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            case .scanning, .selection, .connecting:
                HStack {
                    if model.phase != .selection { ProgressView().controlSize(.small) }
                    Text(model.phase == .connecting ? tr("正在验证音箱…", "Verifying speaker…") :
                         model.phase == .scanning ? tr("查找附近的 Lumina…", "Finding Lumina…") :
                             tr("选择要控制的音箱", "Select a speaker"))
                    Spacer()
                    Button(tr("取消", "Cancel")) { model.close() }
                }
                ForEach(model.candidates) { item in
                    Button { model.connect(item) } label: {
                        HStack {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(item.signal) dBm").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            case .ready, .busy:
                if let status = model.status { controls(status) }
            }
            if !model.message.isEmpty {
                Text(model.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlSize(.small)
    }

    private func controls(_ status: LuminaSnapshot) -> some View {
        let tint = LuminaTint.allCases.first { status.color.prefix(3).elementsEqual($0.rgb) }
        return VStack(spacing: 8) {
            VStack(spacing: 6) {
                HStack {
                    Label(tr("音箱输入", "Speaker input"), systemImage: "cable.connector")
                    Spacer()
                    Menu(status.input.title) {
                        ForEach(LuminaInput.allCases, id: \.self) { input in
                            Button(input.title) { model.send(.input(input)) }
                        }
                    }
                    .frame(width: 140)
                }
                HStack {
                    Label(tr("灯光效果", "Lighting"), systemImage: "lightbulb")
                    Spacer()
                    Menu(status.mode.title) {
                        ForEach(LuminaMode.allCases, id: \.self) { effect in
                            Button(effect.title) { model.send(.light(effect, tint ?? .ice)) }
                        }
                    }
                    .frame(width: 140)
                }
                if status.mode.tintable {
                    HStack(spacing: 10) {
                        Text(tr("灯色", "Color")).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(LuminaTint.allCases, id: \.self) { value in
                            Button { model.send(.light(status.mode, value)) } label: {
                                Circle().fill(value.color)
                                    .overlay(Circle().stroke(.black.opacity(0.15), lineWidth: 0.5))
                                    .frame(width: 16, height: 16)
                                    .padding(2)
                                    .overlay(Circle().stroke(.primary.opacity(tint == value ? 0.8 : 0), lineWidth: 1.5))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(value.title)
                            .accessibilityLabel(value.title)
                            .accessibilityAddTraits(tint == value ? .isSelected : [])
                        }
                    }
                }
            }
            .disabled(model.phase == .busy)
            HStack(spacing: 10) {
                Text(model.phase == .busy ? tr("正在读取音箱…", "Checking speaker…") :
                        tr("回读可能延迟", "Readback may lag"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("刷新", "Refresh")) { model.send() }.disabled(model.phase == .busy)
                Button(tr("断开控制", "Disconnect")) { model.close() }.disabled(model.phase == .busy)
            }
        }
    }
}
