// Draws the app icon. Usage: make <output.iconset>
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}

func oval(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h))
}

/// Artwork on a 1024-point canvas, following the macOS icon grid.
func draw() {
    let context = NSGraphicsContext.current!.cgContext
    let tile = rounded(100, 100, 824, 824, 185)
    NSGradient(colors: [color(0x8E1257), color(0xF23D5E), color(0xFFB03A)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
        .draw(in: tile, angle: 60)
    tile.addClip()

    // Ripples from a thumping foot.
    for (i, w) in [430.0, 560, 700].enumerated() {
        let ripple = oval(512, 222, w, 74 + CGFloat(i) * 22)
        ripple.lineWidth = 12
        color(0xFFFFFF, 0.34 - CGFloat(i) * 0.1).setStroke()
        ripple.stroke()
    }

    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x4A0A2A, 0.5).cgColor)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    // Ears are level meters.
    for (x, tilt, level, hex) in [(404.0, 8.0, 0.88, 0x34D98B), (620.0, -8.0, 0.52, 0xFFC93C)] {
        context.saveGState()
        context.translateBy(x: x, y: 560)
        context.rotate(by: tilt * .pi / 180)
        color(0xFFFFFF).setFill()
        rounded(-62, 0, 124, 286, 62).fill()
        let track = rounded(-32, 50, 64, 204, 32)
        color(0xE9DDE8).setFill()
        track.fill()
        track.addClip()
        color(hex).setFill()
        NSRect(x: -32, y: 50, width: 64, height: 204 * level).fill()
        context.restoreGState()
    }
    color(0xFFFFFF).setFill()
    rounded(252, 238, 520, 400, 96).fill()
    context.endTransparencyLayer()
    context.setShadow(offset: .zero, blur: 0, color: nil)

    let screen = rounded(292, 278, 440, 320, 62)
    color(0x2A1033).setFill()
    screen.fill()
    for x in [420.0, 604.0] {
        color(0xFFFFFF).setFill()
        oval(x, 498, 54, 66).fill()
        color(0x2A1033).setFill()
        oval(x + 8, 510, 18, 20).fill()
    }
    // The nose sits on a heartbeat.
    let pulse = NSBezierPath()
    pulse.move(to: NSPoint(x: 330, y: 380))
    for (x, y) in [(430.0, 380.0), (462, 420), (500, 316), (540, 446), (574, 356), (594, 380), (694, 380)] { pulse.line(to: NSPoint(x: x, y: y)) }
    pulse.lineWidth = 20
    pulse.lineCapStyle = .round
    pulse.lineJoinStyle = .round
    color(0xFF5C8A).setStroke()
    pulse.stroke()
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
