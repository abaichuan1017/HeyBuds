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

// Check the rendered image as well as the asset catalog. A reversed layer
// stack still compiles, but the white earbuds cover all four sound ports.
func checkAppIcon(_ app: URL) throws {
    let image = NSWorkspace.shared.icon(forFile: app.path)
    let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
    image.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
    func brightness(_ x: Int, _ y: Int) -> CGFloat {
        pixels.colorAt(x: x, y: y)!.usingColorSpace(.genericGray)!.whiteComponent
    }
    // Sample the two openings and adjacent faces on each side at Finder size.
    for mirror in [false, true] {
        func x(_ left: Int) -> Int { mirror ? 255 - left : left }
        let tip = brightness(x(78), 113) - brightness(x(69), 118)
        let shell = brightness(x(96), 94) - brightness(x(109), 94)
        print("Earbud port contrast: \(tip), \(shell)")
        guard tip > 0.2 && shell > 0.2 else { throw LaunchFailure("Earbud ports are obscured") }
    }
}
try checkAppIcon(app)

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

func checkHelper() throws {
    let controller = Process()
    let together = CommandLine.arguments.count == 3
    if together {
        let main = URL(fileURLWithPath: CommandLine.arguments[2])
        controller.executableURL = main.appendingPathComponent("Contents/MacOS/HeyBuds")
        controller.arguments = ["--show", "-backgroundMode", "NO", "-menuBattery", "NO"]
        try controller.run()
    }
    defer { if together && controller.isRunning { controller.terminate(); controller.waitUntilExit() } }
    if together {
        try waitFor("Controller before opening Helper", in: controller, matching: checkMenuAndPanel)
    }
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBudsHelper")
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    try waitFor("Helper setup window", in: process) { frames in
        frames.contains { frame in
            let visible = CGDisplayBounds(CGMainDisplayID()).intersection(frame)
            return visible.width >= 470 && visible.height >= 500
        }
    }
    // A transient SwiftUI launch window is insufficient. Require the separate
    // application identities to stay alive together after initial setup.
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    func running(_ child: Process, _ id: String) -> Bool {
        guard child.isRunning, let application = NSRunningApplication(processIdentifier: child.processIdentifier) else { return false }
        return application.isFinishedLaunching && application.bundleIdentifier == id
    }
    guard running(process, "local.heybuds.helper"),
          !together || running(controller, "local.heybuds.app") else {
        throw LaunchFailure("Expected the packaged applications to remain running under their own identities")
    }
}

do {
    if app.lastPathComponent == "HeyBuds Helper.app" {
        try checkHelper()
    } else {
        try checkPanel(background: false)
        try checkPanel(background: true)
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
