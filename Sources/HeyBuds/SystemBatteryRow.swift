import HeyBudsKit
import SwiftUI
import HeyBudsProtocol
import HeyBudsBluetooth

/// This view exists only while the popover is open for a matching system audio device.
struct SystemBatteryRow: View {
    let address: String
    let profile: SystemBatteryProfile
    let threshold: Int
    @ViewState private var display: BatteryDisplay?

    var body: some View {
        VStack {
            if let display, !display.items.isEmpty {
                BatteryRow(display: display, threshold: threshold).padding(.vertical, 6)
            }
        }
        .task(id: profile.model) {
            display = nil
            while !Task.isCancelled {
                let snapshot = try? await SystemBatterySnapshot.read(address: address)
                guard !Task.isCancelled else { return }
                display = snapshot.map { BatteryDisplay(profile: profile, snapshot: $0) }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }
}
