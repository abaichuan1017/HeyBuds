import SwiftUI

struct EdifierView: View {
    @ObservedObject var model: EdifierModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let session = model.session, let input = session.input {
                controls(session, input: input)
            } else if model.active {
                HStack {
                    if model.candidates.isEmpty { ProgressView().controlSize(.small) }
                    Text(model.status)
                    Spacer()
                    Button(tr("取消", "Cancel")) { model.close() }
                }
                ForEach(model.candidates) { item in
                    Button { model.connect(item) } label: {
                        HStack {
                            Text(item.label).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } else {
                HStack {
                    Text(tr("音箱输入与智能背光", "Input & smart backlight"))
                    Spacer()
                    Button(tr("查找音箱", "Find speaker")) { model.scan() }
                }
            }
            if !model.status.isEmpty && (!model.active || model.session?.input != nil) {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.controlSize(.small)
    }

    private func controls(_ session: EdifierSession, input: UInt8) -> some View {
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                choice(tr("音箱输入", "Speaker input"), icon: "cable.connector",
                       options: session.profile.inputs, selected: input - 1) {
                    model.change(.input($0 + 1))
                }
                if let light = session.light {
                    choice(tr("智能背光", "Backlight"), icon: "lightbulb",
                           options: [tr("5 秒", "5 s"), tr("10 秒", "10 s"), tr("20 秒", "20 s"), tr("常亮", "Always on")],
                           selected: light.timer) { timer in
                        model.change(.backlight(.init(timer: timer, sensitivity: light.sensitivity)))
                    }
                    choice(tr("感应灵敏度", "Sensitivity"), icon: "sensor",
                           options: [tr("高", "High"), tr("标准", "Normal"), tr("低", "Low")],
                           selected: light.sensitivity) { level in
                        model.change(.backlight(.init(timer: light.timer, sensitivity: level)))
                    }
                }
            }.disabled(session.busy)

            HStack(spacing: 10) {
                Text("EDIFIER " + session.profile.rawValue).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("刷新", "Refresh")) { model.refresh() }
                Button(tr("断开控制", "Disconnect")) { model.close() }
            }.disabled(session.busy)
        }
    }

    private func choice(_ title: String, icon: String, options: [String], selected: UInt8,
                        change: @escaping (UInt8) -> Void) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Menu(options[Int(selected)]) {
                ForEach(options.indices, id: \.self) { index in
                    Button(options[index]) { change(UInt8(index)) }
                }
            }.frame(width: 140)
        }
    }
}
