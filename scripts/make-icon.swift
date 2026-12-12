import AppKit

// Static rendition for Command Line Tools builds and the README. Xcode uses
// the same SVGs directly, with lighting and refraction supplied by macOS.
let arguments = CommandLine.arguments
guard arguments.count == 2 || (arguments.count == 4 && arguments[2] == "--export") else {
    fatalError("Usage: swift scripts/make-icon.swift output.iconset [--export output.png]")
}
let destination = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let artwork = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("icons/HeyBuds.icon/Assets")

func color(_ hex: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func bitmap(_ size: Int) -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}

let bounds = NSRect(x: 0, y: 0, width: 1024, height: 1024)
let tile = bounds.insetBy(dx: 72, dy: 72)
let output = bitmap(1024)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)!
let background = NSBezierPath(roundedRect: tile, xRadius: 218, yRadius: 218)
NSGradient(colors: [color(0x63D5FF), color(0x2387FD), color(0x133ADA)])!.draw(in: background, angle: -62)

// Keep a narrow rim on the upper and lower faces of each glass shape.
func drawLayer(_ file: String, _ palette: [Int], _ y: ClosedRange<CGFloat>, shadow: CGFloat) {
    let url = artwork.appendingPathComponent(file + ".svg")
    guard let shape = NSImage(contentsOf: url) else { fatalError("Missing artwork: \(url.lastPathComponent)") }
    let mask = bitmap(1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: mask)!
    shape.draw(in: tile)
    NSGraphicsContext.restoreGraphicsState()
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -8), blur: 17, color: color(0x002C9D, alpha: shadow).cgColor)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.clip(to: bounds, mask: mask.cgImage!)
    let band = CGRect(x: 0, y: y.lowerBound, width: 1024, height: y.upperBound - y.lowerBound)
    NSGradient(colors: palette.map { color($0) })!.draw(in: band, angle: -90)
    if shadow > 0 {
        for offset in [-4.0, 2.5] {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(color(0xFFFFFF, alpha: offset < 0 ? 0.88 : 0.60).cgColor)
            context.fill(bounds)
            context.setBlendMode(.destinationOut)
            context.draw(mask.cgImage!, in: bounds.offsetBy(dx: 0, dy: offset))
            context.endTransparencyLayer()
        }
    }
    context.endTransparencyLayer()
    context.restoreGState()
}

drawLayer("01-Stems", [0x69ABFF, 0xA5D0FF, 0xC9E8FF, 0xA9DCFF], 282...560, shadow: 0.30)
drawLayer("02-Shells", [0xFFFFFF, 0xDCEEFF, 0xAAD0FF, 0xC2E9FF], 462...745, shadow: 0.24)
drawLayer("03-Tips", [0xFFFFFF, 0xDAEFFF, 0xB5D5FF, 0xD1F6FF], 460...658, shadow: 0.30)
drawLayer("04-Ports", [0x0061DD, 0x00339C], 485...719, shadow: 0)
NSGraphicsContext.restoreGraphicsState()

let master = output.retagging(with: .sRGB)!
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let filename = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        let rep = bitmap(size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current!.imageInterpolation = .high
        NSGraphicsContext.current!.cgContext.draw(master.cgImage!, in: CGRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        let png = rep.retagging(with: .sRGB)!.representation(using: .png, properties: [:])!
        try png.write(to: destination.appendingPathComponent(filename), options: .atomic)
        if arguments.count == 4 && size == 512 {
            try png.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
        }
    }
}
