// Exercise the packaged executable with WindowServer in the disposable macOS CI session.
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1])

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

struct LaunchFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func hasMenuItem(_ frames: [CGRect]) -> Bool {
    frames.contains { (12...120).contains($0.width) && (16...40).contains($0.height) }
}

func waitFor(_ description: String, in process: Process, matching predicate: ([CGRect]) -> Bool) throws {
    let deadline = Date().addingTimeInterval(25)
    var frames: [CGRect] = []
    repeat {
        guard process.isRunning else {
            throw LaunchFailure("HeyBuds exited while waiting for \(description) (status \(process.terminationStatus))")
        }
        frames = windowFrames(of: process.processIdentifier)
        if predicate(frames) {
            print("\(description). Window sizes: \(frames.map(\.size))")
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    } while Date() < deadline
    throw LaunchFailure("Timed out waiting for \(description). Window sizes: \(frames.map(\.size))")
}

func checkPanel(background: Bool) throws {
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBuds")
    process.arguments = background ? ["-backgroundMode", "YES"] : ["--show", "-backgroundMode", "NO", "-menuBattery", "NO"]
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    if background {
        try waitFor("Menu item hidden in background mode", in: process) { frames in
            NSRunningApplication(processIdentifier: process.processIdentifier)?.isFinishedLaunching == true && !hasMenuItem(frames)
        }
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        reopen.arguments = ["-a", app.path]
        try reopen.run()
        reopen.waitUntilExit()
        guard reopen.terminationStatus == 0 else { throw LaunchFailure("Launch Services could not reopen HeyBuds") }
    }
    try waitFor(background ? "Menu item and panel after reopen" : "Menu item and panel after launch", in: process) { frames in
        hasMenuItem(frames) && frames.contains { (350...400).contains($0.width) && $0.height >= 120 }
    }
}

do {
    try checkPanel(background: false)
    try checkPanel(background: true)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
