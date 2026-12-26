import HeyBudsKit
import SwiftUI
import HeyBudsBluetooth
import HeyBudsProtocol

/// Only transient edits override the device reading. Keyboard and VoiceOver
/// adjustments can update the binding without a pointer tracking callback.
struct BassAdjustment {
    var preview:UInt8?
    var tracking=false
    private var sending=false
    var released:UInt8? { tracking || sending ? nil : preview }

    mutating func request(current:UInt8,writable:Bool) -> UInt8? {
        guard let value=released else { return nil }
        guard writable,value != current else { preview=nil;return nil }
        sending=true
        return value
    }

    mutating func finish() { self=BassAdjustment() }
}

struct BassSlider:View {
    @Bindable var app:AppModel
    let state:BassState
    @ViewState private var edit=BassAdjustment()
    private var writable:Bool {
        app.ready && state.minimum < state.maximum && app.canWrite(Command.setBass,reading:Command.bass)
    }

    var body:some View {
        let title=L("低音引擎","Bass engine")
        let displayed=edit.preview ?? state.current
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(title)
                Spacer()
                Text(String(displayed)).monospacedDigit()
            }.accessibilityHidden(true)
            Slider(value:Binding(get:{ Double(edit.preview ?? state.current) },set:{ edit.preview=UInt8(exactly:$0.rounded()) }),
                   in:Double(state.minimum)...max(Double(state.minimum)+1,Double(state.maximum)),step:1,
                   onEditingChanged:{ edit.tracking=$0 })
                .accessibilityLabel(title).accessibilityValue(String(displayed))
                .disabled(!writable)
                .onChange(of:edit.released) { _,_ in
                    guard let target=edit.request(current:state.current,writable:writable) else { return }
                    let identity=app.sessionID
                    app.perform { session in
                        defer { if app.sessionID == identity { edit.finish() } }
                        return try await session.setBass(target)
                    }
                }
                .onChange(of:app.sessionID) { _,_ in edit.finish() }
        }
    }
}

struct EQEditor:View {
    @Bindable var app:AppModel
    let context:EQEditingContext
    let dismiss:() -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var draft:CustomEQEntry

    init(app:AppModel,context:EQEditingContext,dismiss:@escaping () -> Void) {
        self.app=app;self.context=context;self.dismiss=dismiss
        _draft=ViewState(initialValue:context.entry)
    }

    private var validName:Bool { EQEditingContext.validName(draft,family:context.family) }
    private var canSave:Bool {
        context.isCurrent(in:app) && validName && (draft.id == 0 || draft != context.entry)
            && app.canWrite(Command.setCustomEQ,reading:Command.customEQ)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(L("自定义均衡器","Custom equalizer")).font(.headline)
                Spacer()
                Button(L("全部归零","Set flat")) {
                    withAnimation(reduceMotion ? nil : .smooth(duration:0.18)) {
                        draft.gains=Array(repeating:0,count:draft.gains.count)
                    }
                }
                .controlSize(.small)
                .disabled(app.operationBusy || draft.minimum > 0 || draft.maximum < 0 || draft.gains.allSatisfy { $0 == 0 })
            }
            if let limit=EQEditingContext.nameByteLimit(context.family,bands:draft.frequencies.count) {
                nameField(limit:limit)
            }
            ScrollView {
                VStack(spacing:8) {
                    ForEach(draft.frequencies.indices,id:\.self) { i in band(i) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height:min(320,max(24,CGFloat(draft.frequencies.count)*32-8)))
            if let error=app.error {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Button(L("取消","Cancel"),action:dismiss).keyboardShortcut(.cancelAction)
                    .disabled(app.operationBusy)
                Spacer()
                if app.operationBusy { ProgressView().controlSize(.small) }
                Button(L("保存到耳机","Save to earbuds"),action:save)
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .interactiveDismissDisabled(app.operationBusy)
        .padding(20).frame(width:350)
    }

    private func nameField(limit:Int) -> some View {
        let title=L("预设名称","Preset name")
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(title)
                Spacer()
                Text("\(draft.name.utf8.count)/\(limit) " + L("字节","bytes"))
                    .font(.caption.monospacedDigit()).foregroundStyle(validName ? Color.secondary : Color.orange)
            }
            TextField(title,text:$draft.name).labelsHidden().disabled(app.operationBusy)
            Text(L("仅支持中文、英文字母和数字。","Use Chinese characters, letters A–Z and digits."))
                .font(.caption).foregroundStyle(validName ? Color.secondary : Color.orange)
        }
    }

    private func band(_ index:Int) -> some View {
        let frequency="\(draft.frequencies[index]) Hz"
        let value=String(format:"%+d",Int(draft.gains[index]))
        return HStack(spacing:8) {
            Text(frequency).font(.caption.monospacedDigit()).frame(width:60,alignment:.leading)
                .accessibilityHidden(true)
            Slider(value:Binding(get:{ Double(draft.gains[index]) },set:{ value in
                if let gain=Int8(exactly:value.rounded()) { draft.gains[index]=gain }
            }),in:Double(draft.minimum)...max(Double(draft.minimum)+1,Double(draft.maximum)),step:1)
                .disabled(draft.minimum >= draft.maximum || app.operationBusy)
                .accessibilityLabel(frequency).accessibilityValue(value)
            Text(value).font(.caption.monospacedDigit()).frame(width:32,alignment:.trailing)
                .foregroundStyle(draft.gains[index] == 0 ? Color.secondary : Color.primary)
                .accessibilityHidden(true)
        }.frame(height:24)
    }

    private func save() {
        guard context.isCurrent(in:app) else { dismiss();return }
        guard canSave else { return }
        let saved=draft
        app.perform { session in
            let result=try await session.saveEQ(saved)
            if !Task.isCancelled,context.isCurrent(in:app) { dismiss() }
            return result
        }
    }
}
