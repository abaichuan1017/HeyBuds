import AppKit
import SwiftUI

enum SpeakerIcon: CaseIterable {
    case unavailable, otherOutput, speaker, muted

    var symbol: String {
        switch self {
        case .unavailable, .muted: "hifispeaker"
        case .otherOutput: "hifispeaker.fill"
        case .speaker: "hifispeaker.2.fill"
        }
    }

    var image: NSImage {
        guard let original = NSImage(systemSymbolName: symbol, accessibilityDescription: "HeySpeaker") else {
            return NSImage(named: NSImage.applicationIconName)!
        }
        guard self == .muted else {
            original.isTemplate = true
            return original
        }
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { bounds in
            let size = original.size
            let w = size.width * 17 / size.height
            original.draw(in: NSRect(x: (19-w)/2, y: 0.5, width: w, height: 17))
            let line = NSBezierPath()
            line.move(to: .init(x: 2.5, y: 16))
            line.line(to: .init(x: 16.5, y: 2))
            line.lineCapStyle = .round
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.setBlendMode(.clear)
            line.lineWidth = 4
            line.stroke()
            context.restoreGState()
            NSColor.black.setStroke()
            line.lineWidth = 1.6
            line.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension AudioEvent {
    var name: String {
        switch self {
        case .connected(let name), .disconnected(let name), .volume(let name, _, _): name
        }
    }
    var isVolume: Bool {
        if case .volume = self { return true }
        return false
    }
    var message: String {
        switch self {
        case .connected: tr("音箱已连接", "Speaker connected")
        case .disconnected: tr("音箱已断开", "Speaker disconnected")
        case .volume(_, let value, let mute):
            mute ? tr("已静音", "Muted") : tr("音量 ", "Volume ") + percent(value)
        }
    }
    var symbol: String {
        switch self {
        case .connected: "hifispeaker.2.fill"
        case .disconnected: "hifispeaker"
        case .volume: "hifispeaker.fill"
        }
    }
}

func percent(_ value: Double) -> String {
    "\(Int((value * 100).rounded()))%"
}

struct SpeakerToast: View {
    let event: AudioEvent
    let open: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Group {
            if solid { content.background(Color(nsColor: .windowBackgroundColor), in: shape) }
            else { content.background(.regularMaterial, in: shape) }
        }.padding(2)
    }
    private var content: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: event.symbol).font(.system(size: 28))
                        .frame(width: 44).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.name).font(.system(size: 14, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            if case let .volume(_, level, muted) = event {
                                ProgressView(value: muted ? 0 : level).progressViewStyle(.linear)
                            } else {
                                Circle().fill(event.symbol == "hifispeaker" ? Color.secondary : .green)
                                    .frame(width: 6, height: 6)
                            }
                            Text(event.message).font(.system(size: 11)).foregroundStyle(.secondary)
                                .monospacedDigit().fixedSize()
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 22, height: 22).background(.quaternary, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(tr("关闭提醒", "Dismiss"))
        }.padding(.horizontal, 16).frame(width: 326, height: 74)
    }
}

@MainActor final class ToastPresenter {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 78),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var timer: Task<Void, Never>?
    init() {
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    func show(_ event: AudioEvent, anchor: NSWindow?, open: @escaping () -> Void) {
        guard let frame = (anchor?.screen ?? NSScreen.main)?.visibleFrame else { return }
        timer?.cancel()
        panel.contentView = NSHostingView(rootView: SpeakerToast(event: event, open: open,
                                                                dismiss: { [weak self] in self?.dismiss() }))
        let preferred = (anchor?.frame.midX ?? frame.maxX) - 165
        panel.setFrameOrigin(.init(x: max(frame.minX + 10, min(preferred, frame.maxX - 340)), y: frame.maxY - 90))
        panel.orderFrontRegardless()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(event.isVolume ? 1400 : 3000))
            if !Task.isCancelled { self?.dismiss() }
        }
    }
    func dismiss() {
        timer?.cancel()
        panel.orderOut(nil)
        panel.contentView = nil
    }
}
