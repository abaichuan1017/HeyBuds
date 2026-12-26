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

    struct Position: Equatable {
        let buttonID: ObjectIdentifier
        let windowID: ObjectIdentifier
        let frame: NSRect
        let display: NSRect

        func isAligned(with panel: NSRect) -> Bool {
            // AppKit can shift the arrow horizontally near a display edge.
            // Check the top and the anchor, not a fixed X or a fixed panel size.
            let margin = max(32, frame.height + 8)
            return !panel.isEmpty && display.intersects(panel)
                && abs(panel.maxY - min(frame.minY, display.maxY)) <= margin
                && frame.midX >= panel.minX - margin && frame.midX <= panel.maxX + margin
        }
    }

    @MainActor static func position(of button: NSStatusBarButton) -> Position? {
        guard let window = button.window, window.isVisible else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        func matches(_ screen: NSScreen) -> Bool {
            let thickness = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
            return isPositioned(rect, on: screen.frame, thickness: thickness)
        }
        let screen: NSScreen
        if let owner = window.screen {
            guard matches(owner) else { return nil }
            screen = owner
        } else {
            // AppKit may not assign a screen to a fully auto-hidden menu bar.
            let candidates = NSScreen.screens.filter(matches)
            guard candidates.count == 1, let owner = candidates.first else { return nil }
            screen = owner
        }
        return Position(buttonID: ObjectIdentifier(button), windowID: ObjectIdentifier(window),
                        frame: rect, display: screen.frame)
    }

    // A click proves this button was reachable. On launch and reopen the
    // status item can return a previous host's frame just before moving.
    @MainActor static func presentWhenStable(
        fromClick: Bool, delay: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        position: () -> Position?, present: () -> Bool
    ) async -> Bool {
        await presentWhenReady(delay: delay) {
            guard let initial = position() else { return false }
            if !fromClick {
                // Confirm every candidate on the next frame, including the
                // final retry. Do not wait another full backoff interval.
                try await delay(.milliseconds(16))
                guard !Task.isCancelled, position() == initial else { return false }
            }
            return present()
        }
    }

    /// Retries exist only while an open request or a placement check is pending.
    @MainActor static func presentWhenReady(
        delay: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        attempt: () async throws -> Bool
    ) async -> Bool {
        for milliseconds in [0, 16, 32, 64, 128, 256, 512, 512] {
            do {
                if milliseconds > 0 { try await delay(.milliseconds(milliseconds)) }
                try Task.checkCancellation()
                if try await attempt() { return true }
            } catch { return false }
        }
        return false
    }
}

/// Follow the actual popover window only while it is open. A status button can
/// move between hosts after show() succeeds, leaving the popover at the origin.
@MainActor final class MenuPanelPlacement: NSObject {
    private weak var window: NSWindow?
    private weak var item: NSStatusItem?
    private weak var popover: NSPopover?
    private var check: Task<Void, Never>?
    private var correctionsLeft = 0

    func watch(_ popover: NSPopover, at item: NSStatusItem) {
        guard let window = popover.contentViewController?.view.window, self.window !== window else { return }
        stop()
        self.window = window
        self.item = item
        self.popover = popover
        correctionsLeft = 2
        NotificationCenter.default.addObserver(self, selector: #selector(panelMoved(_:)),
                                               name: NSWindow.didMoveNotification, object: window)
        scheduleCheck()
    }

    func stop() {
        check?.cancel()
        check = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: window)
        window = nil
        popover = nil
        item = nil
    }

    @objc private func panelMoved(_ note: Notification) { scheduleCheck() }

    private func scheduleCheck() {
        guard check == nil, correctionsLeft > 0 else { return }
        check = Task { [weak self] in
            guard let self else { return }
            _ = await MenuBarAnchor.presentWhenReady { self.verifyPlacement() }
            if !Task.isCancelled { self.check = nil }
        }
    }

    private func verifyPlacement() -> Bool {
        guard let popover, popover.isShown, !popover.isDetached, let window,
              popover.contentViewController?.view.window === window else { return true }
        guard let item, item.isVisible, let button = item.button,
              let position = MenuBarAnchor.position(of: button) else { return false }
        guard !position.isAligned(with: window.frame) else { return true }
        correctionsLeft -= 1
        // Re-anchor the existing popover. Never recreate its content or run
        // panelOpened() again just because the original positioning was stale.
        let animates = popover.animates
        popover.animates = false
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.animates = animates
        return correctionsLeft == 0
    }
}
