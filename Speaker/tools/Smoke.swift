import AppKit

// Launch only this bundle. Query window geometry without capturing display content.
let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
let child = Process()
child.executableURL = bundle.appendingPathComponent("Contents/MacOS/HeySpeaker")
child.arguments = ["--show"]
try child.run()
func checkPanel() -> Bool {
    defer {
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }
    for i in 0..<80 {
        Thread.sleep(forTimeInterval: 0.08)
        guard child.isRunning else { break }
        if i < 18 { continue }
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list {
            guard window[kCGWindowOwnerPID as String] as? Int32 == child.processIdentifier,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  (350...402).contains(frame.width), frame.height >= 250 else { continue }
            print("Panel: \(frame.size)")
            return true
        }
    }
    return false
}
exit(checkPanel() ? 0 : 1)
