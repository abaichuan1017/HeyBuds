// Exercise the shipped header controls in a WindowServer session without using Bluetooth.
import AppKit
import SwiftUI

@main
struct HeaderCheck {
    struct Failure: Error, CustomStringConvertible { let description: String }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = Delegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    @MainActor private final class Delegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            Task {
                do {
                    let args = CommandLine.arguments
                    try await check(dark: args.contains("dark"), connected: args.contains("connected"))
                    Foundation.exit(0)
                } catch {
                    FileHandle.standardError.write(Data("\(error)\n".utf8))
                    Foundation.exit(1)
                }
            }
        }
    }

    @MainActor static func check(dark: Bool, connected: Bool) async throws {
        let width = 230, height = 56
        let header = HStack(spacing: 0) {
            DeviceMenu(title: "H") { Button("Bluetooth Settings…") {} }
                .fixedSize()
            Spacer()
            BluetoothStatusButton(connected: connected, actionLabel: "Bluetooth", state: "Fixture", action: {})
        }
        .padding(.horizontal, 8).frame(width: CGFloat(width), height: CGFloat(height))
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(dark ? Color.black : Color.white)

        let host = NSHostingView(rootView: header)
        let window = NSWindow(contentRect: NSRect(x: 50, y: 100, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw Failure(description: "Missing header image")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / CGFloat(width)
        var menuInk = [CGRect]()
        var glyph = CGRect.null
        var oppositeInk = 0
        for x in 0..<bitmap.pixelsWide {
            var column = CGRect.null
            for y in 0..<bitmap.pixelsHigh {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let sample = CGRect(x: x, y: y, width: 1, height: 1)
                let r = pixel.redComponent, g = pixel.greenComponent, b = pixel.blueComponent
                if CGFloat(x) < 80 * scale {
                    let brightness = (r + g + b) / 3
                    if dark ? brightness > 0.45 : brightness < 0.45 { column = column.union(sample) }
                } else if CGFloat(x) > 165 * scale {
                    let blue = b - r > 0.3 && b - g > 0.15
                    let yellow = r - b > 0.35 && g - b > 0.25
                    if connected ? blue : yellow { glyph = glyph.union(sample) }
                    if connected ? yellow : blue { oppositeInk += 1 }
                }
            }
            if !column.isNull {
                if let last = menuInk.last, last.maxX == CGFloat(x) {
                    menuInk[menuInk.count - 1] = last.union(column)
                } else { menuInk.append(column) }
            }
        }
        // The fixture label contains one chevron and one H. Check their actual order and sizes.
        guard menuInk.count == 2, menuInk[0].height < menuInk[1].height,
              !glyph.isNull, glyph.height >= 9 * scale, glyph.height <= 19 * scale, oppositeInk == 0 else {
            throw Failure(description: "Unexpected chevron, title or Bluetooth symbol: \(menuInk), \(glyph), opposite \(oppositeInk)")
        }
        if CommandLine.arguments.contains("--classic") {
            // The classic 36-point circle must extend beyond the symbol on both sides.
            let center = CGPoint(x: glyph.midX, y: glyph.midY)
            func red(at x: CGFloat, _ y: CGFloat) -> CGFloat? {
                bitmap.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.deviceRGB)?.redComponent
            }
            // Aqua separators are translucent. Compare their position against the
            // adjacent background in this rendering, including on 1x displays.
            for (dx, dy): (CGFloat, CGFloat) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                guard let outside = red(at: center.x + dx * 22 * scale, center.y + dy * 22 * scale) else {
                    throw Failure(description: "Missing background sample")
                }
                let rim = (Int(15 * scale)...Int(19 * scale)).compactMap { offset in
                    red(at: center.x + dx * CGFloat(offset), center.y + dy * CGFloat(offset))
                }
                guard rim.contains(where: { abs($0 - outside) > 0.025 }) else {
                    throw Failure(description: "Missing circular bezel at \(dx), \(dy): \(rim), background \(outside)")
                }
            }
        }
        // Each appearance is exercised from both the arrow and the title across the two states.
        let ink = menuInk[connected ? 1 : 0]
        var opened = false
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                                                object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let menu = note.object as? NSMenu, menu.items.contains(where: { $0.title == "Bluetooth Settings…" }) {
                    opened = true
                    menu.cancelTrackingWithoutAnimation()
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let location = host.convert(NSPoint(x: ink.midX / scale, y: host.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw Failure(description: "Missing mouse event") }
            NSApp.postEvent(event, atStart: false)
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while !opened && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        guard opened else { throw Failure(description: "Native device menu did not open at \(location)") }
        print("Header passed: \(dark ? "dark" : "light"), \(connected ? "connected" : "disconnected"); chevron \(menuInk[0]), title \(menuInk[1]), glyph \(glyph)")
    }
}
