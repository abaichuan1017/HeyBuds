import HeyBudsKit
import Foundation
import HeyBudsProtocol

struct EQEditingContext:Identifiable {
    let id=UUID()
    let sessionID:UUID
    let deviceID:String?
    let entry:CustomEQEntry
    let family:EarbudFamily?

    @MainActor init(app:AppModel,entry:CustomEQEntry) {
        sessionID=app.sessionID;deviceID=app.selectedID;self.entry=entry
        family=app.model?.family
    }
    @MainActor func isCurrent(in app:AppModel) -> Bool {
        app.ready && app.sessionID == sessionID && app.selectedID == deviceID
    }

    static func supportsNaming(_ family:EarbudFamily?) -> Bool {
        family == .oppo || family == .huawei
    }

    static func displayName(_ entry:CustomEQEntry,family:EarbudFamily?) -> String {
        if !supportsNaming(family),entry.name == "Custom" { return L("自定义","Custom") }
        return entry.name
    }

    // The name has to fit both the outgoing frame and the readback record.
    static func nameByteLimit(_ family:EarbudFamily?,bands:Int) -> Int? {
        switch family {
        case .oppo: return min(128,248 - 6 - 3 * bands)
        case .huawei: return 24
        default: return nil
        }
    }

    static func validName(_ entry:CustomEQEntry,family:EarbudFamily?) -> Bool {
        guard let limit=nameByteLimit(family,bands:entry.frequencies.count) else { return true }
        return entry.name.utf8.count <= limit && FeatureCodec.validEQName(entry.name)
    }
}
