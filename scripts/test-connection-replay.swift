// CI entry point for comparing the same connection sequence across revisions and systems.
import AppKit
import HeyBudsBluetooth
import HeyBudsProtocol
#if canImport(HeyBudsKit)
import HeyBudsKit
#endif

@main
struct ConnectionReplay {
    struct ReplayError: Error { let message: String }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "HeyBuds-connection-replay-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite), let screen = NSScreen.main else {
            throw ReplayError(message: "A user session and display are required")
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "autoReconnect")
        defaults.set(true, forKey: "backgroundMode")
        let address = ["02", "00", "00", "00", "00", "17"].joined(separator: "-")
        let route = BluetoothAudioRoute(uid: "fixture-output", objectID: 17)
        let output = SystemAudio.Output(route: route, name: "Audio output", address: SystemAudio.bluetoothAddress(in: address))
        var pairedConnected = false
        var outputs: [SystemAudio.Output] = []
        var defaultOutput: UInt32?
        var services = AppServices()
        services.monitor = nil
        services.observeOutputs = nil
        services.discover = { _ in
            let device = DeviceCandidate(id: address, name: "Test headphones", audioConnected: pairedConnected,
                                         classicAddress: address, systemAudioOnly: true)
            return SystemAudio.merge(paired: [device], outputs: outputs, defaultOutput: defaultOutput)
        }
        services.makeSession = { _, _, _, _, _ in throw ReplayError(message: "Unexpected control session") }
        services.openAudio = { _ in preconditionFailure("Unexpected Bluetooth connection") }
        services.closeAudio = { _ in preconditionFailure("Unexpected Bluetooth disconnection") }
        let app = AppModel(catalog: try ModelCatalog(), defaults: defaults, services: services)
        defer { app.stop() }
        var connects = 0, disconnects = 0
        app.onDeviceConnected = { _ in connects += 1 }
        app.onDeviceDisconnected = { _ in disconnects += 1 }
        await app.rescan()
        outputs = [output]
        defaultOutput = route.objectID
        await app.rescan()
        let earlyConnects = connects
        let routeRecognized = app.candidate?.audioRoute == route
        let showIcon = ConnectionPresence.showsStatusItem(background: app.backgroundMode,
            hasConnection: !app.knownConnectedDevices.isEmpty, explicitAccess: false)
        pairedConnected = true
        await app.rescan()
        pairedConnected = false
        defaultOutput = 99
        await app.rescan()
        outputs = []
        await app.rescan()

        let toast = ConnectionToastController()
        defer { toast.dismiss(animated: false, notify: false) }
        let top = NSScreen.screens.map { $0.frame.maxY }.max() ?? screen.frame.maxY
        let stale = NSRect(x: screen.frame.minX, y: top + 1000, width: 22, height: 22)
        toast.show(app: app, device: nil, preview: true, anchor: stale, onOpen: {})
        try await Task.sleep(for: .milliseconds(750))
        guard let panel = NSApp.windows.first(where: { $0.title == "HeyBuds · Connection" && $0.isVisible }) else {
            throw ReplayError(message: "The connection panel did not open")
        }
        let visible = screen.visibleFrame.contains(panel.frame)
        let atRight = abs(panel.frame.maxX - (screen.visibleFrame.maxX - 12)) < 2
        let result: [String: Any] = [
            "earlyConnects": earlyConnects, "matchedRoute": routeRecognized, "showBackgroundIcon": showIcon,
            "totalConnects": connects, "disconnects": disconnects, "toastFullyVisible": visible,
            "toastAtRightEdge": atRight, "toastFrame": NSStringFromRect(panel.frame),
            "screenVisibleFrame": NSStringFromRect(screen.visibleFrame)
        ]
        let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        print("HEYBUDS_REPLAY=" + String(decoding: json, as: UTF8.self))
        if CommandLine.arguments.contains("--require-fixed") {
            guard earlyConnects == 1, routeRecognized, showIcon, connects == 1, disconnects == 1, visible, atRight else {
                throw ReplayError(message: "Connection, background icon or panel position regression")
            }
        }
    }
}
