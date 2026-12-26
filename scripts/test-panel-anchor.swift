// Exercise real AppKit repositioning without using Bluetooth or opening the app.
import AppKit

@main @MainActor final class PanelAnchorCheck: NSObject, NSApplicationDelegate {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = PanelAnchorCheck()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await check() }
    }

    private func check() async {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: nil)
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 207))
        controller.preferredContentSize = controller.view.bounds.size
        popover.contentViewController = controller
        let placement = MenuPanelPlacement()
        func fail(_ message: String) -> Never {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }

        let opened = await MenuBarAnchor.presentWhenStable(fromClick: false, position: {
            item.button.flatMap { MenuBarAnchor.position(of: $0) }
        }) {
            guard let button = item.button else { return false }
            guard let position = MenuBarAnchor.position(of: button) else { return false }
            position.show(popover, at: button)
            return popover.isShown
        }
        guard opened, let window = controller.view.window else { fail("Could not open test popover") }

        // Reproduce the lower-left frame observed on a 1024 × 768 display.
        // First simulate stale placement at didShow, then a move after layout.
        for stage in ["initial placement", "late move"] {
            window.setFrameOrigin(NSPoint(x: 0, y: -8))
            let misplaced = window.frame
            guard misplaced.maxY < 300 else { fail("Could not inject the lower-left position") }
            if stage == "initial placement" { placement.watch(popover, at: item) }
            var stable = 0
            for _ in 0..<80 {
                try? await Task.sleep(for: .milliseconds(25))
                guard popover.isShown, controller.view.window === window else { fail("Popover was closed or replaced") }
                if let button = item.button, let anchor = MenuBarAnchor.position(of: button),
                   abs(window.frame.maxY - anchor.display.maxY) <= 65,
                   window.frame.minX <= anchor.frame.midX, window.frame.maxX >= anchor.frame.midX {
                    stable += 1
                    if stable == 3 { break }
                } else { stable = 0 }
            }
            guard stable == 3 else { fail("Repositioning failed at \(stage): \(window.frame)") }
            print("Menu anchor repaired \(stage) on the same window: \(misplaced) -> \(window.frame)")
        }
        placement.stop()
        placement.watch(popover, at: item)
        placement.stop()
        popover.close()
        try? await Task.sleep(for: .milliseconds(180))
        guard !popover.isShown else { fail("A cancelled correction reopened the panel") }
        NSStatusBar.system.removeStatusItem(item)
        NSApp.terminate(nil)
    }
}
