@testable import HeyBudsKit
import AppKit
import SwiftUI
import Testing
@testable import HeyBuds

private struct ControlsPreview:View {
    let reduceTransparency:Bool
    var body:some View {
        VStack(spacing:16) {
            PanelNavigationHeader(title:"降噪控制 · Noise control",onBack:{})
            GlassEffectContainer(spacing:8) {
                HStack(spacing:20) {
                    ForEach(0..<4) { index in
                        VStack(spacing:8) {
                            Image(systemName:["power","waveform","ear","sparkles"][index])
                                .foregroundStyle(index == 1 ? Color.white : Color.primary)
                                .frame(width:54,height:54)
                                .modifier(ListeningSurface(selected:index == 1,shape:Circle(),reduceTransparency:reduceTransparency))
                            Text(["关闭","降噪","通透","自适应"][index]).font(.system(size:11))
                        }
                    }
                }
            }
            HStack {
                Button("取消 · Cancel") {}.buttonStyle(.glass)
                Button("保存 · Save") {}.buttonStyle(.glassProminent)
                Button("连接 · Connect") {}.buttonStyle(.glassProminent).disabled(true)
            }
        }.padding(16)
    }
}

@Test(arguments:[false,true]) @MainActor
func glassControlsKeepLayout(dark:Bool) {
    for reduceTransparency in [false,true] {
        let content=ControlsPreview(reduceTransparency:reduceTransparency)
            .environment(\.colorScheme,dark ? .dark : .light)
        _=NSApplication.shared
        let size=NSHostingView(rootView:content).fittingSize
        #expect(size.width >= 320 && size.width < 400)
        #expect(size.height >= 150 && size.height < 300)
    }
}

@Test @MainActor
func reducedTransparencyKeepsSelectedNoiseModeOpaque() throws {
    let accent=Color(red:0.12,green:0.4,blue:0.92)
    let content=Color.clear.frame(width:54,height:54)
        .modifier(ListeningSurface(selected:true,shape:Circle(),reduceTransparency:true))
        .accentColor(accent)
    let renderer=ImageRenderer(content:content)
    renderer.scale=1
    let bitmap=NSBitmapImageRep(cgImage:try #require(renderer.cgImage))
    let center=try #require(bitmap.colorAt(x:27,y:27)?.usingColorSpace(.deviceRGB))
    #expect(center.alphaComponent > 0.99)
    #expect(center.blueComponent > center.greenComponent + 0.2)
    #expect(center.greenComponent > center.redComponent + 0.1)
    #expect((bitmap.colorAt(x:0,y:0)?.alphaComponent ?? 1) < 0.01)
}

@Test func navigationReturnsToTheActualParentAndResetsOnDeviceChange() {
    var navigation=PanelNavigation()
    navigation.open(.advanced)
    navigation.open(.settings)
    navigation.open(.device)
    #expect(navigation.page == .device && !navigation.goingBack)
    navigation.back()
    #expect(navigation.page == .settings && navigation.goingBack)
    navigation.back()
    #expect(navigation.page == .advanced && navigation.goingBack)
    navigation.open(.home)
    navigation.back()
    #expect(navigation.page == .home)
}
