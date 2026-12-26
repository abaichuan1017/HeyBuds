// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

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
