// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

enum MenuBarAnchor {
    // A newly hosted status item can report a visible window at the desktop's
    // origin for several frames. Use the owning display, including its offset.
    static func isPositioned(_ frame: NSRect, on screen: NSRect, thickness: CGFloat) -> Bool {
        guard !frame.isEmpty, !screen.isEmpty, thickness.isFinite,
              frame.width <= screen.width, frame.height < screen.height,
              frame.midX >= screen.minX, frame.midX < screen.maxX else { return false }
        let tolerance = max(thickness, frame.height)
        // With a second display directly below the primary one, the temporary
        // origin can look like the top of that display.
        guard frame.minX != 0 || abs(frame.midY) > tolerance else { return false }
        // An auto-hidden menu bar may sit just above its display.
        return abs(screen.maxY - frame.midY) <= tolerance
    }

    @MainActor static func frame(of button: NSStatusBarButton) -> NSRect? {
        guard let window = button.window, window.isVisible else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        func matches(_ screen: NSScreen) -> Bool {
            let thickness = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
            return isPositioned(rect, on: screen.frame, thickness: thickness)
        }
        if let screen = window.screen { return matches(screen) ? rect : nil }
        // AppKit may not assign a screen to a fully auto-hidden menu bar.
        return NSScreen.screens.filter(matches).count == 1 ? rect : nil
    }

    /// Only an outstanding open request can schedule a retry. A settled button
    /// takes the first path without sleeping or starting a background timer.
    @MainActor static func presentWhenReady(
        delay: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        attempt: () -> Bool
    ) async -> Bool {
        for milliseconds in [0, 16, 32, 64, 128, 256, 512, 512] {
            if milliseconds > 0 {
                do { try await delay(.milliseconds(milliseconds)) } catch { return false }
            }
            guard !Task.isCancelled else { return false }
            if attempt() { return true }
        }
        return false
    }
}
