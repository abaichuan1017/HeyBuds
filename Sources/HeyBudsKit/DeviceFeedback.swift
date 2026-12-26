// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import HeyBudsProtocol

/// The share boundary deliberately cannot receive a Bluetooth record, nickname or numeric reading.
package struct DeviceFeedback {
    package typealias Parts = Set<SystemBatteryProfile.Part>
    package enum Outcome: Equatable {
        case noise(NoiseReport)
        case controls(LocalReport)
        case enabled(Parts)
        case unavailable(Parts, Parts?)
        case missingIdentity
        case incomplete
    }

    package let title: String
    package let body: String
    package let url: URL
    package var text: String { title + "\n\n" + body }

    package init?(model: String, outcome: Outcome) {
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

package extension DeviceAdaptation {
    var feedback: DeviceFeedback.Outcome {
        if step == .saved, let profile { return .enabled(profile.battery) }
        if device.adaptationAddress == nil { return .missingIdentity }
        if step == .unavailable { return .unavailable(initialParts, recheckedParts) }
        return .incomplete
    }
}
