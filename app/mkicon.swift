// Renders the app icon iconset: a shaded package cube on an amber squircle.
// Drawn from paths (SF Symbols' license forbids them in app icons). See build.sh to regenerate.
import AppKit

func render(_ px: Int, to url: URL) {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: art sits inset with a ~22.37% corner radius
    let inset = s * 0.085
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let squircle = NSBezierPath(roundedRect: r, xRadius: r.width * 0.2237, yRadius: r.width * 0.2237)
    NSGradient(starting: NSColor(srgbRed: 0.99, green: 0.70, blue: 0.24, alpha: 1),
               ending: NSColor(srgbRed: 0.87, green: 0.38, blue: 0.09, alpha: 1))?
        .draw(in: squircle, angle: -90)

    // Isometric cube: three faces around the centre, lit from the top.
    let c = NSPoint(x: s / 2, y: s / 2), R = s * 0.27, dx = R * cos(.pi / 6)
    let top = NSPoint(x: c.x, y: c.y + R), bottom = NSPoint(x: c.x, y: c.y - R)
    let ul = NSPoint(x: c.x - dx, y: c.y + R / 2), ur = NSPoint(x: c.x + dx, y: c.y + R / 2)
    let ll = NSPoint(x: c.x - dx, y: c.y - R / 2), lr = NSPoint(x: c.x + dx, y: c.y - R / 2)
    for (pts, alpha) in [([c, ul, top, ur], 1.0), ([c, ul, ll, bottom], 0.82), ([c, ur, lr, bottom], 0.62)] {
        let face = NSBezierPath()
        face.move(to: pts[0])
        pts.dropFirst().forEach(face.line)
        face.close()
        NSColor.white.withAlphaComponent(alpha).setFill()
        face.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
                   ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
                   ("512x512", 512), ("512x512@2x", 1024)] {
    render(px, to: out.appendingPathComponent("icon_\(name).png"))
}
print("rendered 10 sizes")
