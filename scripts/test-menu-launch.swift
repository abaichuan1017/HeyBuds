// Exercise the packaged executable with WindowServer in the disposable macOS CI session.
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1])
let process = Process()
process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBuds")
process.arguments = ["--show", "-backgroundMode", "NO", "-menuBattery", "NO"]

for name in ["airpods.pro", "airpods.pro.chargingcase.wireless.fill"] {
    let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    print("Menu bar symbol \(name) available: \(found)")
}
print("Bluetooth template available: \(NSImage(named: NSImage.bluetoothTemplateName) != nil)")

func windowFrames(of pid: pid_t) -> [CGRect] {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.compactMap { window in
        guard window[kCGWindowOwnerPID as String] as? Int32 == pid,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }
}

func checkPanel() throws {
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    let deadline = Date().addingTimeInterval(25)
    var frames: [CGRect] = []
    repeat {
        guard process.isRunning else {
            throw NSError(domain: "HeyBuds launch", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "HeyBuds exited before presenting its panel (status \(process.terminationStatus))"])
        }
        frames = windowFrames(of: process.processIdentifier)
        if frames.contains(where: { (350...400).contains($0.width) && $0.height >= 120 }) {
            print("HeyBuds presented its menu bar panel. Window sizes: \(frames.map(\.size))")
            return
        }
        Thread.sleep(forTimeInterval: 0.25)
    } while Date() < deadline
    throw NSError(domain: "HeyBuds launch", code: 1,
                  userInfo: [NSLocalizedDescriptionKey: "No menu bar panel appeared. Window sizes: \(frames.map(\.size))"])
}

do {
    try checkPanel()
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
