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

    // A status host can be clamped immediately below the menu bar. Only
    // accept a translation by one measured bar height on the owning display.
    static func unclampedFrame(_ frame: NSRect, host: NSRect, on screen: NSRect,
                               visibleTop: CGFloat, thickness: CGFloat) -> NSRect? {
        let inset = screen.maxY - visibleTop
        guard !host.isEmpty, inset > 0, inset <= max(thickness, frame.height) + 8,
              abs(host.maxY - visibleTop) <= 1, abs(host.height - inset) <= 1,
              abs(frame.midY - host.midY) <= 1, abs(frame.midX - host.midX) <= 1 else { return nil }
        let adjusted = frame.offsetBy(dx: 0, dy: inset)
        return isPositioned(adjusted, on: screen, thickness: thickness) ? adjusted : nil
    }

    struct Position: Equatable {
        let buttonID: ObjectIdentifier
        let windowID: ObjectIdentifier
        let frame: NSRect
        let display: NSRect
        var useUpperEdge = false

        @MainActor func show(_ popover: NSPopover, at button: NSStatusBarButton) {
            // A rect entirely outside the button can make AppKit ignore show().
            let edge: CGRectEdge = button.isFlipped ? .minYEdge : .maxYEdge
            let target = useUpperEdge ? button.bounds.divided(atDistance: 1, from: edge).slice : button.bounds
            popover.show(relativeTo: target, of: button, preferredEdge: .minY)
        }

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
        func candidate(_ screen: NSScreen, allowInset: Bool) -> Position? {
            let thickness = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
            var frame = rect
            if !isPositioned(rect, on: screen.frame, thickness: thickness) {
                guard allowInset, let corrected = unclampedFrame(rect, host: window.frame, on: screen.frame,
                    visibleTop: screen.visibleFrame.maxY, thickness: thickness) else { return nil }
                frame = corrected
            }
            return Position(buttonID: ObjectIdentifier(button), windowID: ObjectIdentifier(window),
                            frame: frame, display: screen.frame, useUpperEdge: frame != rect)
        }
        if let owner = window.screen { return candidate(owner, allowInset: true) }
        // AppKit may not assign a screen to a fully auto-hidden menu bar.
        let candidates = NSScreen.screens.compactMap { candidate($0, allowInset: false) }
        return candidates.count == 1 ? candidates.first : nil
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
        position.show(popover, at: button)
        popover.animates = animates
        return correctionsLeft == 0
    }
}
