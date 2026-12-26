import SwiftUI

enum Page: CaseIterable {
    case home, edifier, lumina
    var title: String {
        switch self {
        case .home: "HeySpeaker"
        case .edifier: "EDIFIER M60 / M90"
        case .lumina: "Klipsch ProMedia Lumina 2.1"
        }
    }
}

@MainActor final class SpeakerSession: ObservableObject {
    let audio: AudioModel
    let edifier: EdifierModel
    let lumina: LuminaModel
    private let preferences: UserDefaults?
    @Published var page: Page = .home {
        didSet {
            guard oldValue != page else { return }
            if oldValue == .edifier { edifier.close() }
            if oldValue == .lumina { lumina.close() }
        }
    }
    @Published var connections: Bool {
        didSet { preferences?.set(connections, forKey: "connectionAlerts") }
    }
    @Published var levels: Bool {
        didSet { preferences?.set(levels, forKey: "volumeAlerts") }
    }
    @Published private(set) var marked: Set<String> {
        didSet {
            audio.markedUIDs = marked
            preferences?.set(marked.sorted(), forKey: "speakerUIDs")
        }
    }

    init(demo: Bool = false) {
        let settings: UserDefaults? = demo ? nil : .standard
        preferences = settings
        connections = settings?.object(forKey: "connectionAlerts") as? Bool ?? true
        levels = settings?.object(forKey: "volumeAlerts") as? Bool ?? true
        marked = Set(settings?.stringArray(forKey: "speakerUIDs") ?? [])
        audio = AudioModel(demo: demo)
        edifier = EdifierModel(demo: demo)
        lumina = LuminaModel(demo: demo)
        audio.markedUIDs = marked
    }

    func isSpeaker(_ output: AudioOutput) -> Bool {
        output.isSpeaker || marked.contains(output.uid)
    }

    func toggle(_ output: AudioOutput) {
        guard !output.isSpeaker, !output.uid.isEmpty else { return }
        if marked.contains(output.uid) { marked.remove(output.uid) }
        else { marked.insert(output.uid) }
    }

    var icon: SpeakerIcon {
        guard let current = audio.current else { return .unavailable }
        if audio.muted == true || audio.volume == 0 { return .muted }
        return isSpeaker(current) ? .speaker : .otherOutput
    }
}

private extension View {
    func speakerCard() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
    }
}

private typealias ViewState<Value> = SwiftUI.State<Value>

struct SpeakerPanel: View {
    @ObservedObject var session: SpeakerSession
    @ObservedObject var audio: AudioModel
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewState private var height: CGFloat = 390
    var maxHeight: CGFloat = 640
    var resized: (CGFloat) -> Void = { _ in }

    var body: some View {
        ScrollView {
            content.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { value in
                    guard value > 0, value.isFinite else { return }
                    height = min(maxHeight, value)
                    resized(height)
                }
        }.scrollBounceBehavior(.basedOnSize).frame(width: 360, height: height)
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if session.page == .home {
                header
                outputs
                hardware
            } else {
                HStack(spacing: 10) {
                    Button { session.page = .home } label: {
                        Image(systemName: "chevron.left").frame(width: 16, height: 18)
                    }.buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel(tr("返回", "Back"))
                    Text(session.page.title).font(.system(size: 15, weight: .semibold))
                }
                Group {
                    if session.page == .edifier { EdifierView(model: session.edifier) }
                    else { LuminaView(model: session.lumina) }
                }.speakerCard()
                Text(tr("切换音箱输入可能中断播放。返回或关闭面板会断开蓝牙控制，Mac 输出设置保持不变。",
                        "Changing inputs may interrupt playback. Leaving this page ends Bluetooth control without changing the Mac output setting."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            footer
        }.padding(16).font(.system(size: 13)).frame(width: 360, alignment: .leading)
            .background(solid ? Color(nsColor: .windowBackgroundColor) : Color.clear)
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: audio.current == nil ? "hifispeaker" : "hifispeaker.2.fill")
                    .font(.system(size: 26)).frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(audio.current?.name ?? tr("没有音频输出", "No audio output"))
                        .font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Circle().fill(audio.current == nil ? Color.secondary : .green).frame(width: 6, height: 6)
                        Text(audio.current.map { tr("已连接 · ", "Connected · ") + $0.connection }
                             ?? tr("未连接", "Disconnected")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    Toggle(tr("音箱连接与断开提醒", "Speaker connection alerts"), isOn: $session.connections)
                    Toggle(tr("音箱音量提醒", "Speaker volume alerts"), isOn: $session.levels)
                    Divider()
                    Button(tr("刷新输出设备", "Refresh outputs")) { audio.refresh() }
                    Button(tr("声音设置…", "Sound Settings…")) { settings("Sound") }
                    Divider()
                    Text("HeySpeaker 0.1 Beta 1")
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 18))
                        .frame(width: 26, height: 26)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(tr("设置", "Settings"))
            }
            HStack(spacing: 10) {
                let muted = audio.muted == true
                Button(action: audio.toggleMute) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.3.fill",
                          variableValue: muted ? 1 : (audio.volume ?? 1))
                        .frame(width: 22, height: 22)
                }.disabled(!audio.canMute).buttonStyle(.plain)
                    .help(muted ? tr("取消静音", "Unmute") : tr("静音", "Mute"))
                if let level = audio.volume {
                    Slider(value: Binding(get: { audio.volume ?? 0 }, set: { audio.setVolume($0) }), in: 0...1)
                        .disabled(!audio.canSetVolume).accessibilityLabel(tr("Mac 输出音量", "Mac output volume"))
                    Text(muted ? tr("静音", "Muted") : percent(level))
                        .font(.system(size: 12)).monospacedDigit().frame(width: 42, alignment: .trailing)
                } else {
                    Text(tr("系统音量不可用，请用设备调节", "Use the device’s volume controls"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            if let message = audio.errorMessage {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var outputs: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tr("Mac 声音输出", "Mac audio output")).font(.headline)
            VStack(spacing: 9) {
                if audio.outputs.isEmpty {
                    Text(tr("请先在系统设置中连接音箱", "Connect a speaker in System Settings"))
                        .foregroundStyle(.secondary)
                }
                ForEach(audio.outputs) { output in
                    if output.id != audio.outputs.first?.id { Divider() }
                    outputRow(output)
                }
            }.speakerCard()
            if audio.outputs.contains(where: { !session.isSpeaker($0) }) {
                Text(tr("点图钉将其他输出标记为音箱，接收提醒。", "Pin other outputs to receive speaker alerts."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func outputRow(_ output: AudioOutput) -> some View {
        let selected = audio.current?.id == output.id
        let speaker = session.isSpeaker(output)
        return HStack(spacing: 8) {
            Button { if !selected { audio.select(output) } } label: {
                HStack(spacing: 9) {
                    Image(systemName: speaker ? "hifispeaker.fill" : "hifispeaker")
                        .foregroundStyle(selected ? Color.accentColor : .secondary).frame(width: 18)
                    Text(output.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(output.connection).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor).bold() }
                }.contentShape(Rectangle()).frame(minHeight: 21)
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            if !output.isSpeaker && !output.uid.isEmpty {
                Button { session.toggle(output) } label: {
                    Image(systemName: speaker ? "pin.fill" : "pin").frame(width: 18, height: 21)
                        .foregroundStyle(speaker ? Color.accentColor : .secondary)
                }.buttonStyle(.plain)
                    .help(speaker ? tr("取消音箱标记", "Unmark as speaker") :
                            tr("标记为音箱并启用提醒", "Mark as speaker for alerts"))
            }
        }
    }

    private var hardware: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tr("音箱控制", "Speaker controls")).font(.headline)
            VStack(spacing: 10) {
                link(.edifier, icon: "cable.connector", detail: tr("输入源 · M60 智能背光", "Input · M60 smart backlight"))
                Divider()
                link(.lumina, icon: "lightspectrum.horizontal", detail: tr("输入源 · 灯效与颜色", "Input · Lighting & color"))
            }.speakerCard()
        }
    }

    private func link(_ page: Page, icon: String, detail: String) -> some View {
        Button { session.page = page } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 20).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).fontWeight(.medium)
                    Text(detail).foregroundStyle(.secondary).font(.caption)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption.bold())
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.\(pane)-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
    private var footer: some View {
        HStack {
            Button(tr("蓝牙设置…", "Bluetooth Settings…")) { settings("Bluetooth") }
            Spacer()
            Text("HeySpeaker").foregroundStyle(.tertiary)
            Spacer()
            Button(tr("退出", "Quit")) { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.font(.system(size: 12)).foregroundStyle(.secondary).buttonStyle(.plain)
    }
}
