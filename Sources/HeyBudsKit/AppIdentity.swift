import Foundation

/// The legacy identity is retained only to migrate local settings and prevent
/// two generations of the app from owning the same earbud control session.
package enum AppIdentity {
    package static let name="HeyBuds"
    package static let version="2.0"
    package static let helperVersion="1.0"
    package static let helperBuild="1500"
    package static let repository="HeySound/HeyBuds"
    package static let projectURL=URL(string:"https://github.com/\(repository)")!
    package static let releasesURL=projectURL.appendingPathComponent("releases/latest")
    package static let helperURL=projectURL.appendingPathComponent("releases/download/v2.0/HeySoundHelper-arm64.dmg")
    package static let helperID="local.heybuds.helper"
    package static let bundleID="local.heybuds.app"
    package static let legacyBundleID="local.encobar.app"
    package static let migrationKey="heybudsPreferencesMigratedV1"

    package static func migratedPreferences(current:[String:Any],legacy:[String:Any]) -> [String:Any] {
        guard current[migrationKey] as? Bool != true else { return current }
        var result=current
        let boolKeys:Set<String>=["backgroundMode","connectionTips","menuBattery","autoReconnect","notifyLow"]
        let stringKeys:Set<String>=["language","appearance","selectedDevice"]
        for (key,value) in legacy where result[key] == nil {
            if boolKeys.contains(key),value is Bool { result[key]=value }
            else if (stringKeys.contains(key) || key.hasPrefix("model.")),value is String { result[key]=value }
            else if key == "lowThreshold",let threshold=value as? Int,(1...100).contains(threshold) { result[key]=threshold }
        }
        result[migrationKey]=true
        return result
    }
    package static func migrateLegacyPreferences(defaults:UserDefaults = .standard) {
        let current=defaults.persistentDomain(forName:bundleID) ?? [:]
        guard current[migrationKey] as? Bool != true else { return }
        let legacy=defaults.persistentDomain(forName:legacyBundleID) ?? [:]
        defaults.setPersistentDomain(migratedPreferences(current:current,legacy:legacy),forName:bundleID)
    }
}
