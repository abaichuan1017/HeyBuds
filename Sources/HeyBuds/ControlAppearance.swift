import SwiftUI
import AppKit

struct ListeningSurface<S:Shape>:ViewModifier {
    let selected:Bool
    let shape:S
    private let transparencyOverride:Bool?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(selected:Bool,shape:S,reduceTransparency:Bool?=nil) {
        self.selected=selected; self.shape=shape; self.transparencyOverride=reduceTransparency
    }

    @ViewBuilder func body(content:Content) -> some View {
        if transparencyOverride ?? reduceTransparency {
            content.background(selected ? Color.accentColor : Color(nsColor:.controlBackgroundColor),in:shape)
        } else {
            content.background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial),in:shape)
        }
    }
}

/// Keep the system material and its hit target the same size on all Aqua releases.
struct BluetoothStatusButton: View {
    let connected: Bool
    let actionLabel: String
    let state: String
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Button(action: action) {
            BluetoothGlyph(connected: connected)
                .frame(width: 36, height: 36)
                .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.regularMaterial), in: Circle())
                .overlay { Circle().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1 / displayScale) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(actionLabel).accessibilityValue(state)
        .help(state + " · " + actionLabel)
    }
}
