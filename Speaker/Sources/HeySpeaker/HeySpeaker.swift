import SwiftUI
import Combine

@main struct HeySpeakerApp: App {
    @NSApplicationDelegateAdaptor(SpeakerDelegate.self) private var delegate
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor final class SpeakerDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var session: SpeakerSession!
    private var item: NSStatusItem!
    private let panel = NSPopover()
    private lazy var toast = ToastPresenter()
    private var observations = Set<AnyCancellable>()
    private var pendingVolume: Task<Void, Never>?
    private var currentIcon: SpeakerIcon?
    private var outsideClick: Any?
    private var escape: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i+1 < CommandLine.arguments.count {
            do { try renderPreviews(at: URL(fileURLWithPath: CommandLine.arguments[i+1])) }
            catch { fatalError(String(describing: error)) }
            NSApp.terminate(nil)
            return
        }
        #endif
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            NSApp.terminate(nil)
            return
        }
        session = SpeakerSession()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        panel.delegate = self
        panel.behavior = .applicationDefined
        panel.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        session.audio.onEvent = { [weak self] event in self?.notify(event) }
        session.audio.objectWillChange.merge(with: session.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateIcon() }.store(in: &observations)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.pendingVolume?.cancel()
                self?.panel.close()
                self?.toast.dismiss()
            }.store(in: &observations)
        updateIcon()
        // Wait for Control Center to place the menu extra before anchoring a launch popover.
        if CommandLine.arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.showPanel() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if item != nil { showPanel() }
        return false
    }

    private func updateIcon() {
        let icon = session.icon
        if currentIcon != icon {
            currentIcon = icon
            item.button?.image = icon.image
            item.button?.appearsDisabled = icon == .unavailable
        }
        var hint = ["HeySpeaker"]
        if let name = session.audio.current?.name { hint.append(name) }
        if session.audio.muted == true { hint.append(tr("静音", "Muted")) }
        else if let value = session.audio.volume { hint.append(percent(value)) }
        item.button?.toolTip = hint.joined(separator: " · ")
    }

    private func notify(_ event: AudioEvent) {
        pendingVolume?.cancel()
        guard !panel.isShown, event.isVolume ? session.levels : session.connections else { return }
        if event.isVolume {
            pendingVolume = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self, !panel.isShown else { return }
                present(event)
            }
        } else { present(event) }
    }

    private func present(_ event: AudioEvent) {
        toast.show(event, anchor: item.button?.window) { [weak self] in self?.toggle() }
    }

    @objc private func toggle() {
        if panel.isShown { panel.performClose(nil); return }
        showPanel()
    }

    private func showPanel() {
        guard let button = item.button, !panel.isShown else { return }
        toast.dismiss()
        pendingVolume?.cancel()
        session.audio.refresh()
        let maxHeight = max(260, (button.window?.screen?.visibleFrame.height ?? 800) - 64)
        let view = SpeakerPanel(session: session, audio: session.audio, maxHeight: maxHeight) { [weak self] height in
            self?.panel.contentSize = NSSize(width: 360, height: height)
        }
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        panel.contentViewController = controller
        panel.contentSize = NSSize(width: 360, height: 390)
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        controller.view.window?.makeKey()
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.panel.performClose(nil)
        }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.window === panel.contentViewController?.view.window else { return event }
            panel.performClose(nil)
            return nil
        }
    }

    func popoverWillClose(_ notification: Notification) {
        if let outsideClick { NSEvent.removeMonitor(outsideClick); self.outsideClick = nil }
        if let escape { NSEvent.removeMonitor(escape); self.escape = nil }
        session.page = .home
    }

    func applicationWillTerminate(_ notification: Notification) {
        session?.page = .home
    }
}
