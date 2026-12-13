import AppKit

// Renders the app icon at 1024 px following the macOS icon grid (824 px body, 100 px margin).
func renderIcon(size: CGFloat) -> NSBitmapImageRep {
    let px = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = size / 1024

    let body = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let radius = 185 * s
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(bodyPath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    // Background gradient: deep orange to bright orange
    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let colors = [NSColor(srgbRed: 0.93, green: 0.36, blue: 0.00, alpha: 1).cgColor,
                  NSColor(srgbRed: 1.00, green: 0.56, blue: 0.10, alpha: 1).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.minY), end: CGPoint(x: body.maxX, y: body.maxY), options: [])

    // Meter dial arc (track + filled part)
    let center = CGPoint(x: body.midX, y: body.midY - 20 * s)
    let r = 300 * s
    ctx.setLineCap(.round)
    ctx.setLineWidth(46 * s)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.30).cgColor)
    ctx.addArc(center: center, radius: r, startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
    ctx.strokePath()
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.addArc(center: center, radius: r, startAngle: .pi * 1.25, endAngle: .pi * 0.35, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()

    // Lightning bolt
    let bolt = CGMutablePath()
    let p: [(CGFloat, CGFloat)] = [(560, 800), (330, 470), (490, 470), (440, 215), (700, 575), (535, 575), (600, 800)]
    // Scale the bolt by 0.78 around the dial centre so it sits inside the arc.
    func pt(_ q: (CGFloat, CGFloat)) -> CGPoint {
        CGPoint(x: (515 + (q.0 - 515) * 0.78) * s, y: (492 + (q.1 - 507) * 0.78) * s)
    }
    bolt.move(to: pt(p[0]))
    for point in p.dropFirst() { bolt.addLine(to: pt(point)) }
    bolt.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6 * s), blur: 14 * s, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    ctx.addPath(bolt); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outDir = CommandLine.arguments[1]
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let data = renderIcon(size: CGFloat(size)).representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(outDir)/icon_\(size).png"))
}
print("ok")
