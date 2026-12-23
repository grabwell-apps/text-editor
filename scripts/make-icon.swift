// Draws the app's icon (a page with coloured code lines on a rounded tile) into an .iconset folder.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.42, blue: 0.78, alpha: 1),
               ending: NSColor(srgbRed: 0.09, green: 0.24, blue: 0.52, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    let page = NSRect(x: s * 0.27, y: s * 0.2, width: s * 0.46, height: s * 0.6)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: page, xRadius: s * 0.04, yRadius: s * 0.04).fill()
    let colours: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemBlue, .systemRed]
    let widths: [CGFloat] = [0.30, 0.22, 0.34, 0.18, 0.28, 0.24]
    for (i, w) in widths.enumerated() {
        let indent: CGFloat = (i == 2 || i == 3) ? 0.05 : 0
        colours[i].setFill()
        NSBezierPath(roundedRect: NSRect(x: page.minX + s * (0.06 + indent), y: page.maxY - s * (0.1 + CGFloat(i) * 0.08),
                                         width: s * w, height: s * 0.035), xRadius: s * 0.017, yRadius: s * 0.017).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
