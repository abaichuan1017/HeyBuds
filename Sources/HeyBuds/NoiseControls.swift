import HeyBudsKit
import SwiftUI
import HeyBudsProtocol

struct NoiseChoice: Identifiable {
    let id: NoiseMode
    let target: NoiseMode
    let levels: [NoiseOption]

    static func choices(for options: [NoiseOption], selection: NoiseMode?) -> [Self] {
        let groups = Dictionary(grouping:options) { $0.mode.group }
        return [NoiseMode.off,.anc,.transparency,.adaptive,.talkThru].compactMap { group in
            guard let options = groups[group], let first = options.first else { return nil }
            let target = options.first { $0.mode == selection } ?? options.first { $0.mode == .smart } ?? first
            return Self(id:group,target:target.mode,levels:group == .anc && options.count > 1 ? options : [])
        }
    }
}

struct NoiseControls: View {
    let options: [NoiseOption]
    let selection: NoiseMode?
    let pending: NoiseMode?
    let enabled: Bool
    let select: (NoiseMode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing:8) {
            HStack(spacing:0) {
                ForEach(NoiseChoice.choices(for:options,selection:selection)) { choice in
                    control(choice)
                }
            }
        }
    }

    private func control(_ choice: NoiseChoice) -> some View {
        let group = choice.id
        let selected = selection?.group == group
        let waiting = pending?.group == group
        let showsMenu = selected && !choice.levels.isEmpty
        let label = noiseLabel(group)
        return Button {
            select(choice.target)
        } label: {
            VStack(spacing:8) {
                Image(systemName:noiseSymbol(group)).font(.system(size:22))
                    .symbolEffect(.pulse,isActive:waiting && !reduceMotion)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(width:54,height:54)
                    .modifier(ListeningSurface(selected:selected,shape:Circle()))
                    .overlay {
                        if waiting {
                            Circle().strokeBorder(Color.accentColor,lineWidth:1.5).padding(-3)
                        }
                    }
                    .scaleEffect(!reduceMotion && selected ? 1.035 : 1)
                    .animation(reduceMotion ? nil : .smooth(duration:0.2),value:selected)
                Text(label).font(.system(size:11,weight:selected ? .medium : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(height:16)
                    .opacity(showsMenu ? 0 : 1)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .help(group == .off ? L("关闭降噪与通透，音频保持正常播放。","Turns off noise cancellation and transparency. Audio continues playing.") : label)
        .accessibilityLabel(group == .off ? L("关闭降噪","Noise control off") : label)
        .accessibilityValue(waiting ? L("切换中","Switching") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment:.bottom) {
            if showsMenu {
                NoiseStrengthMenu(options:choice.levels,selection:selection,enabled:enabled,onSelect:select)
                    .frame(maxWidth:.infinity).frame(height:16)
            }
        }
    }
}
