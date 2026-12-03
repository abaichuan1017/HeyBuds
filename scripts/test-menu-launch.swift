// Exercise the packaged executable with WindowServer in the disposable macOS CI session.
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1])

for name in ["airpodspro", "airpodpro.left", "airpodpro.right", "airpodspro.chargingcase.wireless.fill", "person.fill.viewfinder"] {
    let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    precondition(found, "Missing system symbol: \(name)")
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

func hostedMenuItems() -> [CGWindowID: CGRect] {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    var items: [CGWindowID: CGRect] = [:]
    for window in windows {
        guard let layer = window[kCGWindowLayer as String] as? Int32, layer == CGWindowLevelForKey(.statusWindow),
              let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              (12...120).contains(frame.width), (16...40).contains(frame.height),
              CGDisplayBounds(CGMainDisplayID()).contains(frame), frame.minY < 10 else { continue }
        items[id] = frame
    }
    return items
}

struct LaunchFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func hasMenuItem(_ frames: [CGRect]) -> Bool {
    frames.contains { (12...120).contains($0.width) && (16...40).contains($0.height) }
}

func hasAnchoredPanel(_ frames: [CGRect]) -> Bool {
    // This VM has one display. The production popover opens relative to the
    // status button; its window must actually appear at the top of that display.
    let screen = CGDisplayBounds(CGMainDisplayID())
    return frames.contains { frame in
        (350...400).contains(frame.width) && frame.height >= 120
            && (screen.minY-10...screen.minY+65).contains(frame.minY)
            && screen.intersection(frame).width >= frame.width-2
    }
}

func checkMenuAndPanel(_ frames: [CGRect]) -> Bool {
    // From Tahoe, Control Center owns menu extra windows. Filtering WindowServer's
    // list by the app's PID still returns the panel but excludes the menu extra.
    if #available(macOS 26, *) { return hasAnchoredPanel(frames) }
    return hasMenuItem(frames) && frames.contains { frame in
        (350...400).contains(frame.width) && frame.height >= 120 && CGDisplayBounds(CGMainDisplayID()).intersects(frame)
    }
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
            print("\(description). Window frames: \(frames)")
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    } while Date() < deadline
    throw LaunchFailure("Timed out waiting for \(description). Window frames: \(frames)")
}

func checkPanel(background: Bool) throws {
    var initialHostedItems = Set(hostedMenuItems().keys)
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBuds")
    process.arguments = background ? ["-backgroundMode", "YES"] : ["--show", "-backgroundMode", "NO", "-menuBattery", "NO"]
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    if background {
        try waitFor("Background launch without a panel", in: process) { frames in
            NSRunningApplication(processIdentifier: process.processIdentifier)?.isFinishedLaunching == true
                && !hasMenuItem(frames) && !hasAnchoredPanel(frames)
        }
        initialHostedItems = Set(hostedMenuItems().keys)
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        reopen.arguments = ["-a", app.path]
        try reopen.run()
        reopen.waitUntilExit()
        guard reopen.terminationStatus == 0 else { throw LaunchFailure("Launch Services could not reopen HeyBuds") }
    }
    try waitFor(background ? "Menu panel after reopen" : "Menu panel after launch",
                in: process, matching: checkMenuAndPanel)
    if #available(macOS 26, *) {
        let deadline = Date().addingTimeInterval(3)
        var added = hostedMenuItems().filter { !initialHostedItems.contains($0.key) }
        while added.isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            added = hostedMenuItems().filter { !initialHostedItems.contains($0.key) }
        }
        print("New on-screen status item frames: \(Array(added.values))")
    }
}

do {
    try checkPanel(background: false)
    try checkPanel(background: true)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
