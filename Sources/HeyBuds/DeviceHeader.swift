import SwiftUI

struct DeviceMenu<Items: View>: View {
    let title: String
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu(content: items) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

struct BluetoothGlyph: View {
    let connected: Bool
    private static let template = NSImage(named: NSImage.bluetoothTemplateName).map { Image(nsImage: $0) }
        ?? Image(systemName: "antenna.radiowaves.left.and.right")

    var body: some View {
        (connected ? Color.blue : Color.yellow)
            .frame(width: 16, height: 18)
            .mask { Self.template.resizable().scaledToFit() }
            .accessibilityHidden(true)
    }
}
