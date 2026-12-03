// An isolated host for the previous release's Sparkle framework and signed feed.
import AppKit
import Sparkle

@main
@MainActor
final class UpdateRouteCheck: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?

    static func main() {
        let app = NSApplication.shared
        let delegate = UpdateRouteCheck()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        controller.startUpdater()
        controller.updater.checkForUpdateInformation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.fail("Timed out waiting for Sparkle") }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let release = CommandLine.arguments[1]
        let parts = release.components(separatedBy: "-build")
        let version = parts[0]
        let expected = "https://github.com/abaichuan1017/HeyBuds/releases/download/v\(release)/HeyBuds-arm64.dmg"
        guard item.displayVersionString == version, item.fileURL?.absoluteString == expected,
              parts.count == 1 || (parts.count == 2 && parts[1] == item.versionString) else {
            return fail("Unexpected update \(item.displayVersionString), \(item.fileURL?.absoluteString ?? "")")
        }
        print("Sparkle offered HeyBuds \(version) (build \(item.versionString)) on \(ProcessInfo.processInfo.operatingSystemVersionString)")
        Foundation.exit(0)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { fail(error.localizedDescription) }

    private func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        Foundation.exit(1)
    }
}
