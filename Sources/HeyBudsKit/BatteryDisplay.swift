import SwiftUI
import HeyBudsProtocol
import HeyBudsBluetooth

/// A single, ordered set of cells for the panel, connection tip, menu and VoiceOver.
/// A numbered earbud has no confirmed left/right position.
package struct BatteryDisplay: Equatable {
    package enum Part: Hashable {
        case headphones, left, right, earbud(UInt8), enclosure

        package var name: String {
            switch self {
            case .headphones: return L("耳机","Headphones")
            case .left: return L("左耳","Left")
            case .right: return L("右耳","Right")
            case .earbud(let n): return L("耳机 ","Earbud ") + String(n)
            case .enclosure: return L("充电盒","Case")
            }
        }
        package var symbol: String {
            switch self {
            case .headphones: return "headphones"
            case .left: return "airpods.pro.left"
            case .right: return "airpods.pro.right"
            case .earbud: return "earbuds"
            case .enclosure: return EarbudIcon.enclosure
            }
        }
    }

    package struct Item: Identifiable, Equatable {
        package let id: Part
        package let reading: BatteryReading?
        package let placement: String?
        package var side: String? { id == .left ? "L" : id == .right ? "R" : nil }
        package var caption: String { side == nil ? id.name : placement ?? id.name }
        package var value: String {
            guard let reading else { return L("电量未知","Battery unknown") }
            return "\(reading.percent)%" + (reading.charging ? L("，充电中",", charging") : "")
        }
    }

    package let items: [Item]
    package var hasEarbudReading: Bool { items.contains { $0.id != .enclosure && $0.reading != nil } }
    package var menuText: String { items.compactMap { $0.reading.map { "\($0.percent)%" } }.joined(separator:" ") }
    package var nextExpiry: Date? { items.compactMap { $0.reading?.updatedAt }.min()?.addingTimeInterval(BatteryReading.displayLifetime) }

    package init(model: DeviceModel?, state: DeviceState = DeviceState(), now: Date = Date()) {
        func item(_ part: Part, _ reading: BatteryReading?, placement: UInt8? = nil) -> Item {
            Item(id:part,reading:reading?.isCurrent(at:now) == true ? reading : nil,
                 placement:placement.flatMap { wearLabel($0,t500:model?.isT500 == true) })
        }
        let enclosure = item(.enclosure,state.batteries[.enclosure])
        if model?.unassignedEarbudBatteries == true {
            items = [item(.earbud(1),state.unassignedBatteries[1]),item(.earbud(2),state.unassignedBatteries[2]),enclosure]
        } else if model?.singleBattery == true {
            items = [item(.headphones,state.batteries[.left])]
        } else {
            items = [item(.left,state.batteries[.left],placement:state.placement[.left]),
                     item(.right,state.batteries[.right],placement:state.placement[.right]),enclosure]
        }
    }

    /// Only show the fields present in both the reviewed profile and this snapshot.
    package init(profile: SystemBatteryProfile, snapshot: SystemBatterySnapshot, now: Date = Date()) {
        items = SystemBatteryProfile.Part.allCases.compactMap { part -> Item? in
            guard profile.battery.contains(part), snapshot.aggregate == (part == .main) else { return nil }
            let slot: BatterySlot
            let id: Part
            switch part {
            case .main: slot = .left; id = .headphones
            case .left: slot = .left; id = .left
            case .right: slot = .right; id = .right
            case .enclosure: slot = .enclosure; id = .enclosure
            }
            guard let reading = snapshot.batteries[slot], reading.isCurrent(at: now) else { return nil }
            return Item(id: id, reading: reading, placement: nil)
        }
    }

    package var compactItems: [Item] { items.filter { $0.id != .enclosure || $0.reading != nil } }
    package var accessibilityValue: String {
        compactItems.map { $0.id.name + " " + $0.value }.joined(separator:L("，",", "))
    }
}

package extension BatteryReading {
    static let displayLifetime: TimeInterval = 120
    func isCurrent(at now: Date) -> Bool {
        (0...100).contains(percent) && now.timeIntervalSince(updatedAt) < Self.displayLifetime
    }
}

package struct BatteryRow: View {
    package let display: BatteryDisplay
    package let threshold: Int
    package var compact = false
    package init(display: BatteryDisplay, threshold: Int, compact: Bool = false) {
        self.display = display; self.threshold = threshold; self.compact = compact
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package var body: some View {
        let items = compact ? display.compactItems : display.items
        HStack(alignment:.top,spacing:8) {
            ForEach(items) { item in
                BatteryCell(item:item,threshold:threshold,compact:compact)
                    .frame(width:compact ? 88 : nil)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration:0.22),value:items.map(\.id))
    }
}

private struct BatteryCell: View {
    let item: BatteryDisplay.Item
    let threshold: Int
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var appeared = false

    private var tint: Color {
        guard let reading = item.reading else { return .clear }
        if reading.charging { return .green }
        if reading.percent <= threshold { return reading.percent <= 10 ? .red : .orange }
        return .accentColor
    }
    var body: some View {
        let percent = item.reading?.percent
        let size: CGFloat = compact ? 44 : 54
        let stroke: CGFloat = compact ? 2.5 : 3
        let fraction = CGFloat(percent ?? 0) / 100
        VStack(spacing:compact ? 5 : 6) {
            ZStack {
                Circle().stroke(.quaternary,lineWidth:stroke)
                Circle().trim(from:0,to:appeared || reduceMotion ? fraction : 0)
                    .stroke(tint,style:StrokeStyle(lineWidth:stroke,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .smooth(duration:0.4),value:appeared)
                    .animation(reduceMotion ? nil : .smooth(duration:0.32),value:fraction)
                    .onAppear { appeared = true }
                VStack(spacing:2) {
                    Image(systemName:item.id.symbol).font(.system(size:compact ? 14 : 18))
                        .frame(height:compact ? 16 : 20)
                    if let side = item.side {
                        Text(side).font(.system(size:compact ? 9 : 10,weight:.medium)).foregroundStyle(.secondary)
                    }
                }.foregroundStyle(percent == nil ? .secondary : .primary)
            }.frame(width:size,height:size)
            HStack(spacing:3) {
                if item.reading?.charging == true {
                    Image(systemName:"bolt.fill").font(.system(size:9)).foregroundStyle(.green)
                }
                Text(percent.map { "\($0)%" } ?? "—")
                    .font(.system(size:compact ? 12 : 13,weight:.semibold)).monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(value:Double(percent ?? 0)))
            }.frame(height:compact ? 18 : 20)
                .animation(reduceMotion ? nil : .easeOut(duration:0.2),value:percent)
            Text(item.caption).font(.system(size:10)).foregroundStyle(.secondary)
                .lineLimit(1).frame(height:14)
        }.frame(maxWidth:.infinity)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(item.id.name)
            .accessibilityValue(item.value + (item.placement.map { L("，",", ") + $0 } ?? ""))
    }
}
private func wearLabel(_ value:UInt8,t500:Bool) -> String? {
    if t500 { return value == 0 ? L("已入盒","In case") : value == 3 ? L("使用中","In use") : nil }
    switch value { case 1,5:return L("未佩戴","Not worn"); case 3,7:return L("已佩戴","Worn"); case 4:return L("已入盒","In case"); default:return nil }
}
