import HeyBudsKit
import SwiftUI
import HeyBudsBluetooth

struct ManualDeviceSheet: View {
    let app:AppModel
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        let names=Dictionary(grouping:app.candidates + app.hiddenDevices,by:\.name)
        let duplicates=Set(names.filter { $0.value.count > 1 }.keys)
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                Text(L("管理设备","Manage devices")).font(.system(size:16,weight:.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(L("选择在设备菜单中显示的已配对设备。","Choose which paired devices appear in the menu."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    section(visible:true,duplicates:duplicates)
                    section(visible:false,duplicates:duplicates)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,2)
            }
            .frame(maxHeight:300).scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button(L("恢复自动筛选","Restore automatic filtering")) { app.resetManualVisibility() }
                    .disabled(!app.hasManualVisibility)
                    .accessibilityHint(L("清除所有手动显示和隐藏设置。","Clears all manual visibility choices."))
                Spacer()
                Button(L("完成","Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width:360)
        .task { await app.rescan() }
    }
    private func section(visible:Bool,duplicates:Set<String>) -> some View {
        let devices=visible ? app.candidates : app.hiddenDevices
        return VStack(alignment:.leading,spacing:6) {
            Text(visible ? L("已显示","Shown") : L("已隐藏","Hidden"))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            if devices.isEmpty {
                Text(visible ? L("暂无显示的设备","No devices shown") : L("暂无隐藏的设备","No hidden devices"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(devices) { device in
                    row(device,visible:visible,duplicate:duplicates.contains(device.name))
                }
            }
        }
    }
    private func row(_ device:DeviceCandidate,visible:Bool,duplicate:Bool) -> some View {
        let suffix=duplicate ? String((device.classicAddress ?? "").filter(\.isHexDigit).suffix(4)) : ""
        let manual=visible ? app.isManuallyVisible(device.id) : app.isManuallyHidden(device.id)
        let action=visible ? L("隐藏","Hide") : L("显示","Show")
        return HStack(spacing:8) {
            HStack(spacing:6) {
                Text(device.name).lineLimit(1).truncationMode(.middle)
                if !suffix.isEmpty {
                    Text("…\(suffix)").font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize()
                }
                if manual {
                    Text(L("手动","Manual")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal,6).padding(.vertical,2).background(.quaternary,in:Capsule()).fixedSize()
                }
            }.accessibilityHidden(true)
            Spacer(minLength:0)
            Button(action) { app.setManualVisibility(device.id,visible:!visible) }
                .controlSize(.small).fixedSize()
                .accessibilityLabel("\(action) \(device.name) \(suffix)")
                .accessibilityValue(manual ? L("手动","Manual") : L("自动","Automatic"))
        }
        .padding(.horizontal,9).padding(.vertical,6)
        .background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:9))
    }
}
