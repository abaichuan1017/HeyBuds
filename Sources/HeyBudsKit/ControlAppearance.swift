import SwiftUI
import AppKit

package struct ListeningSurface<S:Shape>:ViewModifier {
    package let selected:Bool
    package let shape:S
    private let transparencyOverride:Bool?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    package init(selected:Bool,shape:S,reduceTransparency:Bool?=nil) {
        self.selected=selected; self.shape=shape; self.transparencyOverride=reduceTransparency
    }

    @ViewBuilder package func body(content:Content) -> some View {
        if transparencyOverride ?? reduceTransparency {
            content.background(selected ? Color.accentColor : Color(nsColor:.controlBackgroundColor),in:shape)
        } else {
            content.glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: shape)
        }
    }
}

package struct BluetoothStatusButton: View {
    package init(connected: Bool, actionLabel: String, state: String, action: @escaping () -> Void) {
        self.connected=connected; self.actionLabel=actionLabel; self.state=state; self.action=action
    }
    package let connected: Bool
    package let actionLabel: String
    package let state: String
    package let action: () -> Void

    package var body: some View {
        Button(action: action) {
            BluetoothGlyph(connected: connected).frame(width: 28, height: 28)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel(actionLabel).accessibilityValue(state)
        .help(state + " · " + actionLabel)
    }
}
