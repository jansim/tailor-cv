// Renders the app icon: a CV page with a tape measure across it.
// usage: swift scripts/make-icon.swift <output.iconset>
// then:  iconutil -c icns <output.iconset> -o build/AppIcon.icns  (scripts/build-app.sh does both)
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s / 1024, y: s / 1024)
    func shadow(_ blur: CGFloat, _ alpha: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -blur / 2), blur: blur, color: NSColor.black.withAlphaComponent(alpha).cgColor)
    }

    // Squircle background.
    let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    ctx.saveGState()
    shadow(24, 0.3)
    NSColor(red: 0.12, green: 0.20, blue: 0.36, alpha: 1).setFill()
    bg.fill()
    ctx.restoreGState()
    NSGradient(colors: [NSColor(red: 0.22, green: 0.42, blue: 0.62, alpha: 1),
                        NSColor(red: 0.11, green: 0.18, blue: 0.34, alpha: 1)])!.draw(in: bg, angle: -90)

    // The page: a name, a red heading and lines of text.
    let page = NSRect(x: 292, y: 210, width: 440, height: 600)
    ctx.saveGState()
    shadow(20, 0.3)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: page, xRadius: 18, yRadius: 18).fill()
    ctx.restoreGState()
    NSColor(white: 0.25, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 382, y: 716, width: 260, height: 34), xRadius: 8, yRadius: 8).fill()
    let red = NSColor(red: 0.86, green: 0.21, blue: 0.13, alpha: 1)
    for (y, widths) in [(640, [70, 200]), (470, [70, 200])] {
        red.setFill()
        NSBezierPath(roundedRect: NSRect(x: 340, y: y, width: widths[0], height: 26), xRadius: 6, yRadius: 6).fill()
        NSColor(white: 0.3, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 418, y: y, width: widths[1], height: 26), xRadius: 6, yRadius: 6).fill()
        NSColor(white: 0.78, alpha: 1).setFill()
        for (i, w) in [300, 340, 260].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: 340, y: y - 46 - i * 36, width: w, height: 16), xRadius: 5, yRadius: 5).fill()
        }
    }

    // A tape measure running diagonally across the lower corner, inside the squircle.
    ctx.saveGState()
    bg.addClip()
    ctx.translateBy(x: 512, y: 330)
    ctx.rotate(by: .pi / 7)
    let tape = NSRect(x: -470, y: -60, width: 940, height: 120)
    ctx.saveGState()
    shadow(18, 0.35)
    NSColor(red: 0.98, green: 0.78, blue: 0.20, alpha: 1).setFill()
    NSBezierPath(rect: tape).fill()
    ctx.restoreGState()
    NSColor(red: 0.30, green: 0.22, blue: 0.05, alpha: 0.85).setFill()
    for i in 0...46 {
        let height: CGFloat = i % 5 == 0 ? 52 : 28
        NSBezierPath(rect: NSRect(x: tape.minX + 10 + CGFloat(i) * 20, y: tape.maxY - height, width: 5, height: height)).fill()
    }
    ctx.restoreGState()
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
