import AppKit

// Draw the cabinet, tweeter and woofer directly at each iconset resolution.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func paint(_ shape: NSBezierPath, _ colors: [Int], _ angle: CGFloat = -70) {
    NSGradient(colors: colors.map(color))!.draw(in: shape, angle: angle)
}

func disc(_ y: CGFloat, _ radius: CGFloat, _ colors: [Int], _ angle: CGFloat = -65) {
    paint(NSBezierPath(ovalIn: NSRect(x: 512-radius, y: y-radius, width: radius*2, height: radius*2)),
          colors, angle)
}

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
    let background = NSBezierPath(roundedRect: .init(x: 72, y: 72, width: 880, height: 880),
                                  xRadius: 210, yRadius: 210)
    paint(background, [0x63ebff, 0x1789ff, 0x213ed5])
    let box = NSRect(x: 284, y: 186, width: 456, height: 652)
    context.saveGState()
    context.setShadow(offset: .init(width: 0, height: -18), blur: 32,
                      color: color(0x002aa1).withAlphaComponent(0.58).cgColor)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: box, xRadius: 104, yRadius: 104).fill()
    context.restoreGState()
    paint(NSBezierPath(roundedRect: box.insetBy(dx: 4, dy: 4), xRadius: 100, yRadius: 100),
          [0xffffff, 0xe9f8ff, 0xabd9ff])
    disc(684, 79, [0x9bd5ff, 0xffffff])
    disc(684, 72, [0x07368d, 0x118bf2])
    disc(684, 30, [0xffffff, 0x90d8ff])
    disc(411, 173, [0x7cc9ff, 0xffffff])
    disc(411, 164, [0x15309a, 0x006ee9, 0x42cdff])
    disc(411, 135, [0x5cdaff, 0x077bf7, 0x0d44b3])
    disc(411, 112, [0x123bb7, 0x148bff, 0x60e8ff])
    disc(411, 62, [0xffffff, 0xb7eaff, 0x64b1ff])
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try draw(size * scale).write(to: folder.appendingPathComponent(name))
    }
}
