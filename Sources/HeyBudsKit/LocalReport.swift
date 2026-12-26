// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

/// Feedback uses fixed semantic labels. No Bluetooth names, addresses, raw
/// responses, firmware strings, saved keys or personal EQ names are included.
package struct LocalReport: Equatable, Identifiable {
    package var id: [String] { lines }
    package let lines: [String]
    @MainActor package init(device: DeviceCandidate, session: LocalSession?, scanned: Bool) {
        let none = L("无", "None")
        func list(_ names: [String]) -> String { names.isEmpty ? none : names.joined(separator: ", ") }
        var result = [L("已识别的服务", "Recognized services") + " · " + list(device.localServices.map(\.label))]
        let audio = ["A2DP", "HFP", "HSP", "AVRCP"].filter(device.audioServices.contains)
        if !audio.isEmpty { result.append(L("音频服务", "Audio services") + " · " + list(audio)) }
        let families = device.advertisedControlFamilies.map(\.rawValue).sorted()
        if !families.isEmpty { result.append(L("广播的服务类别", "Advertised families") + " · " + list(families)) }
        if let session {
            result.append(L("当前协议", "Active protocol") + " · " + session.service.label)
            let status = session.reportedFields
            result.append(L("已读取", "Read") + " · " + list(status))
            let verified = session.service.controls.compactMap { key -> String? in
                guard let values = session.profile.verified[key] else { return nil }
                return key.title + " (" + list(values.map(\.title).sorted()) + ")"
            }
            result.append(L("双向验证通过", "Verified both ways") + " · " + list(verified))
        } else if device.controlKey == nil {
            result.append(L("无法确认蓝牙身份，未测试控制连接。", "Bluetooth identity unavailable. Control connection not tested."))
        } else {
            result.append(scanned ? L("未建立可读的控制连接。", "No readable control session.") :
                            L("尚未完成服务检测。", "Service check incomplete."))
        }
        lines = result
    }
}

package extension LocalSession {
    var reportedFields: [String] {
        var result = [String]()
        if !state.batteries.isEmpty { result.append(L("电量", "Battery")) }
        if !state.placement.isEmpty { result.append(L("佩戴", "Wear status")) }
        if state.codec != nil { result.append(L("编解码器", "Codec")) }
        if state.firmware != nil { result.append(L("固件", "Firmware")) }
        if state.noise != nil { result.append(LocalControl.listening.title) }
        result += service.controls.filter { $0 != .listening && available.contains($0) }.map(\.title)
        return result
    }
}
