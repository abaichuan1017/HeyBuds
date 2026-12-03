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
            content.glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: shape)
        }
    }
}

struct BluetoothStatusButton: View {
    let connected: Bool
    let actionLabel: String
    let state: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BluetoothGlyph(connected: connected).frame(width: 28, height: 28)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel(actionLabel).accessibilityValue(state)
        .help(state + " · " + actionLabel)
    }
}
