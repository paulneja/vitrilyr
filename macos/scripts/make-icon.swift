import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)

    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func blob(_ center: CGPoint, _ radius: CGFloat, _ color: NSColor) {
        let g = CGGradient(colorsSpace: space, colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray,
                           locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    blob(CGPoint(x: 260, y: 760), 520, NSColor(srgbRed: 0.36, green: 0.85, blue: 0.68, alpha: 0.95))
    blob(CGPoint(x: 820, y: 700), 480, NSColor(srgbRed: 0.35, green: 0.50, blue: 1.00, alpha: 0.9))
    blob(CGPoint(x: 640, y: 220), 520, NSColor(srgbRed: 0.98, green: 0.42, blue: 0.62, alpha: 0.9))
    blob(CGPoint(x: 200, y: 260), 360, NSColor(srgbRed: 1.00, green: 0.78, blue: 0.38, alpha: 0.7))

    let pane = CGRect(x: 210, y: 300, width: 604, height: 424)
    let panePath = CGPath(roundedRect: pane, cornerWidth: 120, cornerHeight: 120, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.addPath(panePath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(panePath)
    ctx.clip()
    let sheen = CGGradient(colorsSpace: space, colors: [NSColor.white.withAlphaComponent(0.45).cgColor,
                                                        NSColor.white.withAlphaComponent(0.0).cgColor] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: pane.maxY), end: CGPoint(x: 0, y: pane.midY), options: [])
    ctx.restoreGState()
    ctx.addPath(panePath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
    ctx.setLineWidth(5)
    ctx.strokePath()

    func line(_ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ alpha: CGFloat) {
        let rect = CGRect(x: 512 - width / 2, y: y - height / 2, width: width, height: height)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
        ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        ctx.fillPath()
    }
    line(620, 300, 34, 0.45)
    line(512, 420, 58, 1.0)
    line(404, 260, 34, 0.45)
    ctx.restoreGState()

    ctx.addPath(shape)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    ctx.setLineWidth(4)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
