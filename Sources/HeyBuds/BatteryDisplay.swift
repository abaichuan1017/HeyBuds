import SwiftUI
import HeyBudsProtocol
import HeyBudsBluetooth

/// A single, ordered set of cells for the panel, connection tip, menu and VoiceOver.
/// A numbered earbud has no confirmed left/right position.
struct BatteryDisplay: Equatable {
    enum Part: Hashable {
        case headphones, left, right, earbud(UInt8), enclosure

        var name: String {
            switch self {
            case .headphones: return L("耳机","Headphones")
            case .left: return L("左耳","Left")
            case .right: return L("右耳","Right")
            case .earbud(let n): return L("耳机 ","Earbud ") + String(n)
            case .enclosure: return L("充电盒","Case")
            }
        }
        var symbol: String {
            switch self {
            case .headphones: return "headphones"
            case .left: return "airpods.pro.left"
            case .right: return "airpods.pro.right"
            case .earbud: return "earbuds"
            case .enclosure: return EarbudIcon.enclosure
            }
        }
    }

    struct Item: Identifiable, Equatable {
        let id: Part
        let reading: BatteryReading?
        let placement: String?
        var side: String? { id == .left ? "L" : id == .right ? "R" : nil }
        var caption: String { side == nil ? id.name : placement ?? id.name }
        var value: String {
            guard let reading else { return L("电量未知","Battery unknown") }
            return "\(reading.percent)%" + (reading.charging ? L("，充电中",", charging") : "")
        }
    }

    let items: [Item]
    var hasEarbudReading: Bool { items.contains { $0.id != .enclosure && $0.reading != nil } }
    var menuText: String { items.compactMap { $0.reading.map { "\($0.percent)%" } }.joined(separator:" ") }
    var nextExpiry: Date? { items.compactMap { $0.reading?.updatedAt }.min()?.addingTimeInterval(BatteryReading.displayLifetime) }

    init(model: DeviceModel?, state: DeviceState = DeviceState(), now: Date = Date()) {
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
    init(profile: SystemBatteryProfile, snapshot: SystemBatterySnapshot, now: Date = Date()) {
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

    var compactItems: [Item] { items.filter { $0.id != .enclosure || $0.reading != nil } }
    var accessibilityValue: String {
        compactItems.map { $0.id.name + " " + $0.value }.joined(separator:L("，",", "))
    }
}

extension BatteryReading {
    static let displayLifetime: TimeInterval = 120
    func isCurrent(at now: Date) -> Bool {
        (0...100).contains(percent) && now.timeIntervalSince(updatedAt) < Self.displayLifetime
    }
}

struct BatteryRow: View {
    let display: BatteryDisplay
    let threshold: Int
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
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
