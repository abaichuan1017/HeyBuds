// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A reviewed list of macOS battery fields for one exact Bluetooth product name.
/// This is separate from control profiles. It cannot select a transport or enable writes.
public struct SystemBatteryProfile: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case main, left, right, enclosure = "case"
    }
    public let model: String
    public let battery: Set<Part>

    public init(data: Data) throws {
        guard data.count <= 1024,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json.count == 2, let name = json["model"] as? String,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              name.range(of: #"^[\p{L}0-9][\p{L}0-9 +()._-]{2,63}$"#, options: .regularExpression) != nil,
              name.range(of: #"(?i)(?:[a-f0-9]{2}[-._ ]?){6}|\d{7}|\.local$"#, options: .regularExpression) == nil,
              name.contains(where: \.isLetter),
              let keys = json["battery"] as? [String] else { throw ProtocolError.invalidPayload }
        let parts = Set(keys.compactMap(Part.init(rawValue:)))
        guard parts.count == keys.count,
              parts.contains(.main) ? parts.count == 1 : !parts.isDisjoint(with: [.left, .right])
        else { throw ProtocolError.invalidPayload }
        model = name
        battery = parts
    }

    static func load(from bundle: Bundle) throws -> [String: Self] {
        var result: [String: Self] = [:]
        for url in bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
            where url.lastPathComponent.hasPrefix("SystemBattery-") {
            let profile = try Self(data: Data(contentsOf: url))
            guard result.updateValue(profile, forKey: profile.model.lowercased()) == nil
            else { throw ProtocolError.invalidPayload }
        }
        return result
    }
}
