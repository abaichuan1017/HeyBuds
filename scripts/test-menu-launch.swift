// Exercise the packaged executable with WindowServer in the disposable macOS CI session.
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1])

print("Bluetooth template available: \(NSImage(named: NSImage.bluetoothTemplateName) != nil)")

// Keep both window and display coordinates in WindowServer's top-left space.
func displayBounds() -> [CGRect] {
    NSScreen.screens.compactMap { screen in
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDisplayBounds(number.uint32Value)
    }
}

func windowFrames(of pid: pid_t) -> [CGRect]? {
    guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
    return windows.compactMap { window in
        guard window[kCGWindowOwnerPID as String] as? Int32 == pid,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }
}

func hostedMenuItems() -> [CGWindowID: CGRect] {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let screens = displayBounds()
    var items: [CGWindowID: CGRect] = [:]
    for window in windows {
        guard let layer = window[kCGWindowLayer as String] as? Int32, layer == CGWindowLevelForKey(.statusWindow),
              let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              (12...120).contains(frame.width), (16...40).contains(frame.height),
              screens.contains(where: { $0.contains(frame) && frame.minY < $0.minY + 10 }) else { continue }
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
if #available(macOS 26, *) {
    for name in ["airpods.pro", "airpods.pro.chargingcase.wireless.fill"] {
        let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        print("Menu bar symbol \(name) available: \(found)")
    }
    try checkAppIcon(app)
} else {
    // Classic uses the pre-Tahoe icon and the original SF Symbols names.
    for name in ["airpodspro", "airpodpro.left", "airpodpro.right", "airpodspro.chargingcase.wireless.fill", "person.fill.viewfinder"] {
        guard NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil else {
            throw LaunchFailure("Missing system symbol: \(name)")
        }
    }
}

func hasMenuItem(_ frames: [CGRect]) -> Bool {
    frames.contains { (12...120).contains($0.width) && (16...40).contains($0.height) }
}

func isPanel(_ frame: CGRect) -> Bool {
    (350...400).contains(frame.width) && frame.height >= 120
}

func isAnchoredPanel(_ frame: CGRect, on screen: CGRect) -> Bool {
    isPanel(frame) && (screen.minY - 10...screen.minY + 65).contains(frame.minY)
        && screen.intersection(frame).width >= frame.width - 2
}

// Ignore a single transient layout pass. This wider band is only for early
// failure diagnostics. Passing still requires three identical anchored frames.
func misplacedPanel(_ frames: [CGRect], _ screens: [CGRect]) -> CGRect? {
    frames.first { frame in
        isPanel(frame) && !screens.contains { screen in
            (screen.minY - 64...screen.minY + 120).contains(frame.minY)
                && screen.intersection(frame).width >= frame.width - 48
        }
    }
}

enum WindowState: Equatable {
    case hidden
    case visible(CGRect)
}

func checkMenuAndPanel(_ frames: [CGRect], _ screens: [CGRect]) -> WindowState? {
    // Tahoe hosts menu extras in Control Center. Earlier systems still expose
    // the menu item under the controller PID and use the legacy visibility check.
    if #available(macOS 26, *) {
        return frames.first { frame in screens.contains { isAnchoredPanel(frame, on: $0) } }.map(WindowState.visible)
    }
    guard hasMenuItem(frames) else { return nil }
    return frames.first { frame in
        isPanel(frame) && screens.contains { $0.intersects(frame) }
    }.map(WindowState.visible)
}

func checkHelperWindow(_ frames: [CGRect], _ screens: [CGRect]) -> WindowState? {
    frames.first { frame in
        screens.contains { screen in
            let visible = screen.intersection(frame)
            return visible.width >= 470 && visible.height >= 500
        }
    }.map(WindowState.visible)
}

func waitFor(_ description: String, in process: Process, monitorPanel: Bool = false,
             matching predicate: ([CGRect], [CGRect]) throws -> WindowState?) throws {
    let deadline = Date().addingTimeInterval(25)
    let pid = process.processIdentifier
    // The legacy test returned on the first visible frame. Observe the
    // position for two seconds so an animation is distinguishable from drift.
    var requiredSamples = 3
    if #unavailable(macOS 26), monitorPanel { requiredSamples = 9 }
    var firstVisible: [CGRect]?, lastFrames: [CGRect] = []
    var previousMisplacement: CGRect?
    var previous: WindowState?
    var streak = 0, longest = 0, samples = 0
    repeat {
        guard process.isRunning else {
            throw LaunchFailure("PID \(pid) exited while waiting for \(description) (status \(process.terminationStatus))")
        }
        let screens = displayBounds()
        guard !screens.isEmpty, let frames = windowFrames(of: pid) else {
            throw LaunchFailure("WindowServer snapshot unavailable for \(description) (PID \(pid)). Displays: \(screens)")
        }
        samples += 1
        if firstVisible == nil && !frames.isEmpty { firstVisible = frames }
        if #available(macOS 26, *), monitorPanel {
            let misplaced = misplacedPanel(frames, screens)
            if let previousMisplacement, let misplaced {
                throw LaunchFailure("Misplaced panel during \(description) (PID \(pid), samples \(samples - 1) and \(samples)). "
                    + "Displays: \(screens). Panel frames: \(previousMisplacement), \(misplaced)")
            }
            previousMisplacement = misplaced
        }
        lastFrames = frames
        if let target = try predicate(frames, screens) {
            streak = previous == target ? streak + 1 : 1
            previous = target
            longest = max(longest, streak)
            if streak >= requiredSamples {
                if #unavailable(macOS 26), monitorPanel, case .visible(let frame) = target,
                   !screens.contains(where: { isAnchoredPanel(frame, on: $0) }) {
                    print("::warning::Classic panel remained away from the menu bar during \(description). Displays: \(screens). Frame: \(frame)")
                }
                print("\(description) (PID \(pid), \(streak) stable samples). Window frames: \(frames)")
                return
            }
        } else { streak = 0 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    } while Date() < deadline
    throw LaunchFailure("Timed out waiting for \(description) (PID \(pid), \(samples) samples, longest stable match \(longest)/\(requiredSamples)). "
        + "Displays: \(displayBounds()). First nonempty frames: \(firstVisible ?? []). Last frames: \(lastFrames)")
}

func checkPanel(background: Bool) throws {
    var initialHostedItems = Set(hostedMenuItems().keys)
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBuds")
    process.arguments = background ? ["-backgroundMode", "YES"] : ["--show", "-backgroundMode", "NO", "-menuBattery", "NO"]
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    if background {
        try waitFor("Background launch without a panel", in: process) { frames, screens in
            // Even a misplaced panel is visible. Never allow it to disappear
            // and then pass a later hidden sample on the same launch.
            if frames.contains(where: isPanel) {
                throw LaunchFailure("Unexpected panel on background launch. Displays: \(screens). Window frames: \(frames)")
            }
            guard NSRunningApplication(processIdentifier: process.processIdentifier)?.isFinishedLaunching == true,
                  !hasMenuItem(frames) else { return nil }
            return .hidden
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
                in: process, monitorPanel: true, matching: checkMenuAndPanel)
    if #available(macOS 26, *) {
        // Hosted status items are diagnostic only and may already exist on reopen.
        let added = hostedMenuItems().filter { !initialHostedItems.contains($0.key) }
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
        try waitFor("Controller before opening Helper", in: controller, monitorPanel: true, matching: checkMenuAndPanel)
    }
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/HeyBudsHelper")
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    try waitFor("Helper setup window", in: process, matching: checkHelperWindow)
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
    if ["HeyBuds Helper.app", "HeySound Helper.app"].contains(app.lastPathComponent) {
        try checkHelper()
    } else if #available(macOS 26, *) {
        let rounds = 6
        for round in 1...rounds {
            for background in [false, true] {
                let trial = "Round \(round)/\(rounds) \(background ? "background + reopen" : "cold launch")"
                print(trial)
                do { try checkPanel(background: background) }
                catch { throw LaunchFailure("\(trial): \(error.localizedDescription)") }
            }
        }
    } else {
        try checkPanel(background: false)
        try checkPanel(background: true)
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
