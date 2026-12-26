#if DEBUG
import SwiftUI

// Render only our own views, off screen, with synthetic data.
@MainActor func renderPreviews(at directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    func save<Content: View>(_ content: Content, _ name: String, dark: Bool = false) throws {
        let view = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: .init(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        window.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: directory.appendingPathComponent(name + ".png"))
    }
    for page in Page.allCases {
        let session = SpeakerSession(demo: true)
        session.page = page
        let panel = SpeakerPanel(session: session, audio: session.audio)
        try save(panel.content, String(describing: page))
        try save(panel.content, "\(page)-dark", dark: true)
    }
    let name = "ProMedia Lumina 2.1"
    let examples: [AudioEvent] = [.connected(name), .disconnected(name), .volume(name, 0.42, false), .volume(name, 0.42, true)]
    try save(VStack(spacing: 8) {
        HStack(spacing: 20) {
            ForEach(SpeakerIcon.allCases, id: \.self) { icon in
                Image(nsImage: icon.image)
            }
        }
        ForEach(examples.indices, id: \.self) { index in
            SpeakerToast(event: examples[index], open: {}, dismiss: {})
        }
    }.padding(), "alerts")
}
#endif
