import AppKit

let files = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
func color(_ h: Int, _ a: CGFloat = 1) -> NSColor {
  NSColor(
    srgbRed: CGFloat(h >> 16) / 255, green: CGFloat((h >> 8) & 255) / 255,
    blue: CGFloat(h & 255) / 255, alpha: a)
}
for sz in [16, 32, 128, 256, 512] {
  for mult in 1...2 {
    let pixels = sz * mult
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bmp)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let g = ctx.cgContext
    g.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let body = NSBezierPath(
      roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872), xRadius: 209, yRadius: 209)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x11264C, 0.33)
    shadow.shadowOffset = NSSize(width: 0, height: -13)
    shadow.shadowBlurRadius = 25
    shadow.set()
    color(0x1B3A80).setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0x142867), color(0x264FCD), color(0x518BFF)])!.draw(
      in: body, angle: 67)
    color(0xFFFFFF, 0.32).setStroke()
    body.lineWidth = 5
    body.stroke()
    g.translateBy(x: 512, y: 512)
    for (index, angle) in [-0.8, 0.55].enumerated() {
      g.saveGState()
      g.rotate(by: angle)
      let ring = NSBezierPath(ovalIn: NSRect(x: -355, y: -157, width: 710, height: 314))
      ring.lineWidth = 47
      (index == 0 ? color(0x88EAFF) : color(0xFAFEFF)).setStroke()
      ring.stroke()
      g.restoreGState()
    }
    let orb = NSBezierPath(ovalIn: NSRect(x: -84, y: -84, width: 168, height: 168))
    NSGradient(starting: color(0x7AE2F4), ending: color(0xFFFFFF))!.draw(in: orb, angle: 77)
    color(0xFFF5BD).setFill()
    NSBezierPath(ovalIn: NSRect(x: 236, y: 120, width: 104, height: 104)).fill()
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(sz)x\(sz)" + (mult == 2 ? "@2x" : "") + ".png"
    try bmp.representation(using: .png, properties: [:])!.write(
      to: files.appendingPathComponent(name))
  }
}
